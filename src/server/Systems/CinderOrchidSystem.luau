--!strict
-- [Creatures] Cinder Orchid: Ashwater's Cinder Terrace plant (docs/blackline/CREATURES.md).
--
-- Anchors (active arena): <Arena>.Encounters.CinderOrchid
--   OrchidRoot   the plant base on its plinth (LookVector = facing, out over the terrace)
--   LedgeZone    axis-aligned box over the terrace (the fight volume)
-- No folder in the active arena: dormant. Tuning: src/shared/Encounters/CreatureConfig.luau (Orchid).
--
-- One mechanic, server-authoritative: EMBER VOLLEY.
--   While combat is live and a living, unshielded combatant stands inside LedgeZone the orchid cycles:
--     Charge  cups glow (ChargeSeconds)
--     Mark    three impact circles are painted on the floor (MarkSeconds, about 1 s to step out). Aware: the
--             first circle sits under a player on the ledge (other players get the next circles), the rest
--             fill in beside it; every pair of circles keeps SafeGap of clear floor between their edges.
--     Fire    embers arc into the circles (TravelSeconds), then everyone still inside a circle takes Damage
--             through WeaponSystem.hazardDamage (spawn shield, live play and HQ rules apply) and a short burn
--             (BurnTicks x BurnDamage, stops on death / downed / round end).
--     Recover then CycleCooldown before the next volley.
--   Downed players, spectators and HQ players are never targeted or hit (they are not in the target list).
--
-- Replicated (CreatureFxController): Model tag "CinderOrchid", attributes VisualKit, State, StateSeq,
-- StateEndsAt, StateDuration; remote CreatureFx "OrchidMark" / "OrchidFire"; character attribute
-- CinderBurnUntil (server time) while burning.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local State = require(Shared.State)
local CreatureConfig = require(Shared.Encounters.CreatureConfig)
local MapSystem = require(script.Parent.MapSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)
local C = require(script.Parent.CreatureCommon)

local CFG = CreatureConfig.Orchid
local FX = CreatureConfig.Fx
local UP = C.UP

local CinderOrchidSystem = {}

type Enc = {
	token: number,
	arena: Model?,
	root: BasePart,
	zone: BasePart,
	folder: Folder, -- runtime folder (model + dev anchors)
	model: Model,
	stateSeq: number,
	volleys: number,
	dev: boolean,
}

local enc: Enc? = nil
local tokenSeq = 0
local logLines: { string } = {}
local refresh: () -> () = function() end

local function logLine(text: string)
	print("[CinderOrchid] " .. text)
	table.insert(logLines, string.format("[%.1f] %s", C.now(), text))
	while #logLines > 12 do
		table.remove(logLines, 1)
	end
end

local function isLive(token: number): boolean
	local e = enc
	return e ~= nil and e.token == token
end

local function waitFor(token: number, seconds: number): boolean
	local t = 0
	while t < seconds do
		if not isLive(token) then
			return false
		end
		t += task.wait(math.min(0.1, seconds - t + 0.01))
	end
	return isLive(token)
end

local function setState(name: string, duration: number)
	local e = enc
	if e == nil then
		return
	end
	e.stateSeq += 1
	e.model:SetAttribute("State", name)
	e.model:SetAttribute("StateDuration", duration)
	e.model:SetAttribute("StateEndsAt", C.now() + duration)
	e.model:SetAttribute("StateSeq", e.stateSeq) -- written last: clients react to this one
end

-- ===== placeholder model (one Model, VisualKit "cinder_orchid") =====

local STONE = Color3.fromRGB(46, 38, 36)
local STEM = Color3.fromRGB(120, 44, 18)
local PETAL = Color3.fromRGB(255, 104, 24)
local PETAL_TIP = Color3.fromRGB(255, 196, 60)
local CUP = Color3.fromRGB(255, 220, 110)

local function buildModel(parent: Instance, base: CFrame): Model
	local model = Instance.new("Model")
	model.Name = "CinderOrchid"
	model:SetAttribute("VisualKit", CFG.VisualKit)
	model:SetAttribute("DisplayName", CFG.DisplayName)
	local function at(x: number, y: number, z: number): Vector3
		return base:PointToWorldSpace(Vector3.new(x, y, z))
	end
	local pivot = C.part(model, "Pivot", { Size = Vector3.new(1, 1, 1), CFrame = base, Transparency = 1 })
	model.PrimaryPart = pivot

	local imported = C.importVisual(CFG.VisualKit, base, model, nil)
	-- Cups: ember muzzles (also kept with an imported mesh, so the client always has an origin).
	local cups: { BasePart } = {}
	for i = 1, 3 do
		local a = math.rad(-40 + (i - 1) * 40)
		local cupPos = at(math.sin(a) * 2.6, 7.2 + (if i == 2 then 1.2 else 0), -math.cos(a) * 1.4)
		local cup = C.part(model, "Cup" .. i, {
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(1.3, 1.3, 1.3),
			CFrame = CFrame.new(cupPos),
			Color = CUP,
			Material = Enum.Material.Neon,
			Transparency = if imported then 1 else 0.15,
		})
		C.light(cup, PETAL, 10, 0.8)
		table.insert(cups, cup)
	end
	if imported == nil then
		-- Basalt mound with glowing seams.
		C.part(model, "Mound", {
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(6, 3, 6),
			CFrame = base * CFrame.new(0, 0.6, 0),
			Color = STONE,
			Material = Enum.Material.Basalt,
		})
		for i = 0, 3 do
			local a = math.rad(i * 90 + 20)
			C.rod(model, "Seam", at(0, 1.6, 0), at(math.cos(a) * 2.9, 0.3, math.sin(a) * 2.9), 0.18, PETAL, Enum.Material.Neon)
		end
		-- Molten stems up to each cup.
		local crown = at(0, 4.5, 0)
		C.rod(model, "Stem", at(0, 1.5, 0), crown, 0.9, STEM, Enum.Material.Rock)
		for _, cup in cups do
			C.rod(model, "Stem", crown, cup.Position - Vector3.new(0, 0.6, 0), 0.45, STEM, Enum.Material.Rock)
			-- Petals around each cup.
			for k = 0, 4 do
				local a = math.rad(k * 72)
				local petal = C.part(model, "Petal", {
					Size = Vector3.new(0.16, 0.9, 2.2),
					CFrame = CFrame.new(cup.Position) * CFrame.Angles(0, a, 0) * CFrame.Angles(math.rad(-55), 0, 0) * CFrame.new(0, 0, -1.1),
					Color = if k % 2 == 0 then PETAL else PETAL_TIP,
					Material = Enum.Material.Neon,
				})
				petal:SetAttribute("Petal", true)
			end
		end
		-- Crystal shards at the base.
		for i = 0, 4 do
			local a = math.rad(i * 72 + 36)
			C.part(model, "Crystal", {
				Size = Vector3.new(0.6, 1.8, 0.6),
				CFrame = CFrame.new(at(math.cos(a) * 2.2, 1.4, math.sin(a) * 2.2)) * CFrame.Angles(math.rad(20), a, math.rad(15)),
				Color = CUP,
				Material = Enum.Material.Glass,
				Transparency = 0.25,
			})
		end
		local emitter = Instance.new("ParticleEmitter")
		emitter.Name = "Embers"
		emitter.Color = ColorSequence.new(PETAL_TIP, Color3.fromRGB(255, 60, 20))
		emitter.LightEmission = 1
		emitter.Size = NumberSequence.new(0.3, 0)
		emitter.Lifetime = NumberRange.new(1, 2)
		emitter.Rate = 8
		emitter.Speed = NumberRange.new(1.5, 3)
		emitter.SpreadAngle = Vector2.new(40, 40)
		emitter.Acceleration = Vector3.new(0, 2.5, 0)
		emitter.Parent = cups[2]
	end
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model:SetAttribute("State", "Idle")
	model:SetAttribute("StateSeq", 0)
	model.Parent = parent
	CollectionService:AddTag(model, "CinderOrchid")
	return model
end

-- ===== the volley =====

local function farEnough(centres: { Vector3 }, p: Vector3, minSep: number): boolean
	for _, c in centres do
		if C.flatDistance(c, p) < minSep then
			return false
		end
	end
	return true
end

-- Up to CFG.Circles floor centres: the first under `primary`, then other players on the ledge, then fill-ins
-- beside the first (perpendicular to the orchid's line of fire, then along it). Every centre stays inside the
-- zone, within MaxCircleRange, and keeps 2R + SafeGap from the others (the obvious safe gaps).
local function pickCentres(e: Enc, primary: Vector3, others: { Vector3 }): { Vector3 }
	local R = CFG.Radius
	local minSep = 2 * R + CFG.SafeGap
	local rootPos = e.root.Position
	local function fit(p: Vector3): Vector3?
		local q = C.clampToBox(e.zone, p, R * 0.6)
		local away = Vector3.new(q.X - rootPos.X, 0, q.Z - rootPos.Z)
		if away.Magnitude < R + 2 then
			-- hugging the plant: the circle lands just in front of it instead (still covers them partly)
			local out = if away.Magnitude > 0.1 then away.Unit else Vector3.new(e.root.CFrame.LookVector.X, 0, e.root.CFrame.LookVector.Z).Unit
			q = Vector3.new(rootPos.X, q.Y, rootPos.Z) + out * (R + 2)
		end
		if C.flatDistance(q, rootPos) > CFG.MaxCircleRange then
			return nil
		end
		return C.floorUnder(q + Vector3.new(0, 3, 0), 24)
	end
	local centres: { Vector3 } = {}
	local first = fit(primary)
	if first == nil then
		return centres
	end
	table.insert(centres, first)
	for _, o in others do
		if #centres >= CFG.Circles then
			break
		end
		local q = fit(o)
		if q and farEnough(centres, q, minSep) then
			table.insert(centres, q)
		end
	end
	local dir = Vector3.new(first.X - rootPos.X, 0, first.Z - rootPos.Z)
	dir = if dir.Magnitude > 0.1 then dir.Unit else Vector3.new(e.root.CFrame.LookVector.X, 0, e.root.CFrame.LookVector.Z).Unit
	local perp = Vector3.new(-dir.Z, 0, dir.X)
	local side = if math.random() < 0.5 then 1 else -1
	local candidates = {
		first + perp * minSep * side,
		first - perp * minSep * side,
		first - dir * minSep,
		first + dir * minSep,
		first + perp * minSep * 2 * side,
		first - perp * minSep * 2 * side,
		first + (perp + dir).Unit * minSep * 1.1,
		first + (-perp + dir).Unit * minSep * 1.1,
	}
	for _, cand in candidates do
		if #centres >= CFG.Circles then
			break
		end
		local q = fit(cand)
		if q and farEnough(centres, q, minSep) then
			table.insert(centres, q)
		end
	end
	return centres
end

local function burn(model: Model)
	local untilAt = C.now() + CFG.BurnTicks * CFG.BurnTick
	model:SetAttribute("CinderBurnUntil", untilAt)
	task.spawn(function()
		for _ = 1, CFG.BurnTicks do
			task.wait(CFG.BurnTick)
			local root = C.rootOf(model)
			if
				model.Parent == nil
				or root == nil
				or C.aliveHumanoid(model) == nil
				or model:GetAttribute("Downed")
				or not State.isCombatLive()
			then
				break
			end
			WeaponSystem.hazardDamage(model, CFG.BurnDamage, CFG.DamageSourceId, root.Position + UP)
		end
		if model.Parent and model:GetAttribute("CinderBurnUntil") == untilAt then
			model:SetAttribute("CinderBurnUntil", nil)
		end
	end)
end

-- One full volley. `forced`: dev only (fires at the caller even with nobody on the ledge).
local function volley(token: number, forcedAt: Vector3?): string
	local e = enc :: Enc
	local targets = {}
	for _, t in C.targetsIn(e.zone) do
		if not t.shielded then
			table.insert(targets, t)
		end
	end
	local primary: Vector3
	local others: { Vector3 } = {}
	if forcedAt then
		primary = forcedAt
	elseif #targets == 0 then
		return "nobody on the ledge"
	else
		local pick = targets[math.random(1, #targets)]
		primary = pick.root.Position
		for _, t in targets do
			if t ~= pick then
				table.insert(others, t.root.Position)
			end
		end
	end
	setState("Charge", CFG.ChargeSeconds)
	if not waitFor(token, CFG.ChargeSeconds) then
		return "cleared"
	end
	local centres = pickCentres(e, primary, others)
	if #centres == 0 then
		setState("Idle", 0)
		return "no room for circles"
	end
	setState("Mark", CFG.MarkSeconds)
	Net.event("CreatureFx"):FireAllClients(FX.OrchidMark, e.model, centres, CFG.Radius, CFG.MarkSeconds)
	if not waitFor(token, CFG.MarkSeconds) then
		return "cleared"
	end
	setState("Fire", CFG.TravelSeconds)
	Net.event("CreatureFx"):FireAllClients(FX.OrchidFire, e.model, centres, CFG.Radius, CFG.TravelSeconds)
	if not waitFor(token, CFG.TravelSeconds) then
		return "cleared"
	end
	local hits = 0
	for _, t in C.livingTargets() do
		local pos = t.root.Position
		for _, c in centres do
			local dy = pos.Y - c.Y
			if C.flatDistance(pos, c) <= CFG.Radius and dy >= -1 and dy <= CFG.HitHeight then
				if WeaponSystem.hazardDamage(t.model, CFG.Damage, CFG.DamageSourceId, c + UP) then
					hits += 1
					burn(t.model)
				end
				break -- one circle per target
			end
		end
	end
	e.volleys += 1
	setState("Recover", 0.5)
	return string.format("volley %d: %d circles, %d hit", e.volleys, #centres, hits)
end

local function runLoop(token: number)
	local wasEmpty = true
	while isLive(token) do
		local e = enc :: Enc
		if not (CFG.Enabled and State.isCombatLive()) then
			wasEmpty = true
			task.wait(0.5)
			continue
		end
		local occupied = false
		for _, t in C.targetsIn(e.zone) do
			if not t.shielded then
				occupied = true
				break
			end
		end
		if not occupied then
			if not wasEmpty then
				setState("Idle", 0)
			end
			wasEmpty = true
			task.wait(CFG.TickSeconds)
		elseif wasEmpty then
			wasEmpty = false
			setState("Alert", 0.5)
			waitFor(token, CFG.FirstVolleyDelay)
		else
			logLine(volley(token, nil))
			if isLive(token) then
				setState("Idle", 0)
			end
			waitFor(token, CFG.CycleCooldown)
		end
	end
end

-- ===== lifecycle =====

local function clear(reason: string)
	local e = enc
	if e == nil then
		return
	end
	enc = nil
	e.folder:Destroy()
	logLine("cleared (" .. reason .. ")")
end

local function spawnAt(root: BasePart, zone: BasePart, arena: Model?, dev: boolean, extra: Instance?)
	clear("respawn")
	tokenSeq += 1
	local folder = Instance.new("Folder")
	folder.Name = "CinderOrchidEncounter"
	if extra then
		extra.Parent = folder
	end
	local model = buildModel(folder, root.CFrame)
	folder.Parent = MapSystem.runtime
	enc = {
		token = tokenSeq,
		arena = arena,
		root = root,
		zone = zone,
		folder = folder,
		model = model,
		stateSeq = 0,
		volleys = 0,
		dev = dev,
	}
	task.spawn(runLoop, tokenSeq)
	logLine("spawned" .. (if dev then " (dev)" else ""))
end

local function spawnFromFolder(folder: Instance, arena: Model)
	local root = C.partIn(folder, "OrchidRoot")
	local zone = C.partIn(folder, "LedgeZone")
	if not (root and zone) then
		warn("[CinderOrchid] Encounters.CinderOrchid is missing OrchidRoot or LedgeZone; dormant")
		return
	end
	spawnAt(root, zone, arena, false, nil)
end

-- ===== dev (Studio only, through DevCommands /cwcreature orchid ...) =====

local function devHere(caller: Player?): string
	local root = C.rootOf(if caller then caller.Character else nil)
	if root == nil then
		return "No character"
	end
	local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	look = if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
	local floor = C.floorUnder(root.Position + look * 18)
	local baseCf = CFrame.lookAt(floor, floor - look)
	local holder = Instance.new("Folder")
	holder.Name = "DevAnchors"
	local anchor = C.part(holder, "OrchidRoot", { Size = Vector3.new(2, 0.2, 2), CFrame = baseCf, Transparency = 1 })
	local zone = C.part(holder, "LedgeZone", {
		Size = Vector3.new(56, 24, 56),
		CFrame = CFrame.new(floor - look * 16 + Vector3.new(0, 10, 0)),
		Transparency = 1,
	})
	spawnAt(anchor, zone, C.arenaModel(), true, holder)
	return "Test Cinder Orchid 18 studs ahead (volleys only while combat is live)"
end

local function describe(): string
	local e = enc
	local head = if e == nil
		then "dormant (no Encounters.CinderOrchid in the active arena, or no live round)"
		else string.format(
			"state=%s volleys=%d dev=%s onLedge=%d",
			tostring(e.model:GetAttribute("State")),
			e.volleys,
			tostring(e.dev),
			#C.targetsIn(e.zone)
		)
	return head .. " | log:\n  " .. table.concat(logLines, "\n  ")
end

-- args: { sub, ... } e.g. { "spawn", "here" } / { "fire" } / { "state" } / { "clear" }
function CinderOrchidSystem.dev(caller: Player?, args: { string }): string
	local sub = string.lower(args[1] or "state")
	if sub == "state" then
		return describe()
	elseif sub == "here" or (sub == "spawn" and string.lower(args[2] or "") == "here") then
		return devHere(caller)
	elseif sub == "spawn" then
		clear("dev respawn")
		local folder = C.anchorFolder("CinderOrchid")
		local arena = C.arenaModel()
		if folder == nil or arena == nil then
			return "No Encounters.CinderOrchid in the active arena (use: spawn here)"
		end
		spawnFromFolder(folder, arena)
		return "Respawned on the arena anchors"
	elseif sub == "fire" then
		local e = enc
		if e == nil then
			return "No orchid (use /cwcreature orchid spawn here)"
		end
		local root = C.rootOf(if caller then caller.Character else nil)
		local at = if root then root.Position else e.zone.Position
		local token = e.token
		task.spawn(function()
			logLine("dev fire: " .. volley(token, at))
		end)
		return "Volley started at you (damage only lands while combat is live)"
	elseif sub == "clear" then
		clear("dev")
		return "Cleared"
	end
	return "Usage: /cwcreature orchid [state | spawn [here] | fire | clear]"
end

function CinderOrchidSystem.reset()
	clear("reset")
end

function CinderOrchidSystem.init()
	C.registerKiller(CFG.DamageSourceId, CFG.DisplayName)
	refresh = C.bindLifecycle({
		folderName = "CinderOrchid",
		enabled = function()
			return CFG.Enabled
		end,
		owns = function(arena: Model?)
			local e = enc
			return e ~= nil and e.arena == arena
		end,
		spawn = spawnFromFolder,
		clear = clear,
	})
end

function CinderOrchidSystem.start()
	refresh()
end

return CinderOrchidSystem
