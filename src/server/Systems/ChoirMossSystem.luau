--!strict
-- [Creatures] Choir Moss: Ashwater's Choir Hollow creature (docs/blackline/CREATURES.md).
--
-- Anchors (active arena): <Arena>.Encounters.ChoirMoss
--   MossRoot     moss mound on the chamber floor (cloud centre)
--   ChamberZone  axis-aligned box over the chamber interior
--   Stalks       Folder of 2-4 glowing stalk Parts (CanQuery on, attribute StalkId): shots and melee hit them
--   Exit1, Exit2 the two doorways; the cloud never reaches them
-- No folder in the active arena: dormant. Tuning: src/shared/Encounters/CreatureConfig.luau (Moss).
--
-- One mechanic, server-authoritative: SLOWING CHOIR.
--   While combat is live and a living combatant is inside ChamberZone, every CloudInterval:
--     Swell  the tubes sing and a ring marks the coming cloud's edge (SwellSeconds)
--     Cloud  a cloud spreads from MossRoot to its radius over SpreadSeconds and holds CloudSeconds. Anyone
--            inside it (and inside the chamber) is Slowed (StatusSystem, SlowFactor 0.6 = 40% slow), refreshed
--            each SlowTick so it ends just after they step out. No damage (CloudDamage 0).
--   Radius = BaseRadius x (1 - ShrinkPerStalk x broken stalks at the Swell), at least MinRadius, and always
--   ExitClearance short of both exits, so the two doorways stay clear.
--   Stalks: StalkHealth each. A shot or melee hit through WeaponSystem's world handler breaks one (it dims,
--   stops taking hits); it regrows after StalkRegrowSeconds. Breaking stalks shrinks the NEXT cloud.
--   Spawn-shielded (ForceField), downed, spectating and HQ players are never slowed.
--
-- Replicated (CreatureFxController): Model tag "ChoirMoss", attributes VisualKit, State, StateSeq, StateEndsAt,
-- StateDuration, CloudRadius, Broken; stalk tag "ChoirMossStalk" with StalkHP, StalkMaxHP, Broken;
-- remote CreatureFx "MossSwell" / "MossCloud" / "StalkBreak".

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local State = require(Shared.State)
local CreatureConfig = require(Shared.Encounters.CreatureConfig)
local MapSystem = require(script.Parent.MapSystem)
local StatusSystem = require(script.Parent.StatusSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)
local C = require(script.Parent.CreatureCommon)

local CFG = CreatureConfig.Moss
local FX = CreatureConfig.Fx
local STALK_TAG = "ChoirMossStalk"

local ChoirMossSystem = {}

type Stalk = {
	part: BasePart,
	hp: number,
	broken: boolean,
	breakSeq: number,
	owned: boolean, -- created by the dev command (destroyed on clear) instead of an arena anchor
	orig: { Transparency: number, CanQuery: boolean, Material: Enum.Material },
}

type Enc = {
	token: number,
	arena: Model?,
	root: BasePart,
	zone: BasePart,
	exits: { BasePart },
	stalks: { Stalk },
	byPart: { [BasePart]: Stalk },
	folder: Folder,
	devStalks: Folder?,
	model: Model,
	stateSeq: number,
	clouds: number,
	dev: boolean,
}

local enc: Enc? = nil
local tokenSeq = 0
local logLines: { string } = {}
local shotAt: { [Player]: number } = {}
local refresh: () -> () = function() end

local function logLine(text: string)
	print("[ChoirMoss] " .. text)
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

local function setState(name: string, duration: number, extra: { [string]: any }?)
	local e = enc
	if e == nil then
		return
	end
	e.stateSeq += 1
	if extra then
		for k, v in extra do
			e.model:SetAttribute(k, v)
		end
	end
	e.model:SetAttribute("State", name)
	e.model:SetAttribute("StateDuration", duration)
	e.model:SetAttribute("StateEndsAt", C.now() + duration)
	e.model:SetAttribute("StateSeq", e.stateSeq) -- written last
end

-- ===== placeholder model (one Model, VisualKit "choir_moss") =====

local MOSS = Color3.fromRGB(34, 52, 30)
local MOSS_DARK = Color3.fromRGB(22, 30, 22)
local TUBE = Color3.fromRGB(120, 255, 190)
local TUBE_ALT = Color3.fromRGB(170, 130, 255)

local function buildModel(parent: Instance, base: CFrame): Model
	local model = Instance.new("Model")
	model.Name = "ChoirMoss"
	model:SetAttribute("VisualKit", CFG.VisualKit)
	model:SetAttribute("DisplayName", CFG.DisplayName)
	local pivot = C.part(model, "Pivot", { Size = Vector3.new(1, 1, 1), CFrame = base, Transparency = 1 })
	model.PrimaryPart = pivot
	if C.importVisual(CFG.VisualKit, base, model, nil) == nil then
		for i, spec in { { 0, 0, 7.5, 3.4 }, { 2.6, 1.4, 5, 2.4 }, { -2.4, -1.6, 5.5, 2.6 }, { 1, -2.8, 4, 2 } } do
			C.part(model, "Mound", {
				Shape = Enum.PartType.Ball,
				Size = Vector3.new(spec[3], spec[4], spec[3]),
				CFrame = base * CFrame.new(spec[1], spec[4] * 0.3, spec[2]),
				Color = if i == 1 then MOSS else MOSS_DARK,
				Material = Enum.Material.Grass,
			})
		end
		-- Singing tubes (organ pipes of glowing reed): the client pulses parts named "Tube".
		local rng = Random.new(7)
		for i = 1, 9 do
			local a = math.rad(i * 40)
			local r = 0.8 + rng:NextNumber() * 2.2
			local h = 2.5 + rng:NextNumber() * 4
			local footPos = base:PointToWorldSpace(Vector3.new(math.cos(a) * r, 1.2, math.sin(a) * r))
			local tube = C.part(model, "Tube", {
				Shape = Enum.PartType.Cylinder,
				Size = Vector3.new(h, 0.55, 0.55),
				CFrame = CFrame.new(footPos + Vector3.new(0, h / 2, 0)) * CFrame.Angles(0, 0, math.rad(90)),
				Color = if i % 3 == 0 then TUBE_ALT else TUBE,
				Material = Enum.Material.Neon,
			})
			tube:SetAttribute("TubeIndex", i)
			C.part(model, "TubeMouth", {
				Shape = Enum.PartType.Cylinder,
				Size = Vector3.new(0.3, 0.85, 0.85),
				CFrame = CFrame.new(footPos + Vector3.new(0, h, 0)) * CFrame.Angles(0, 0, math.rad(90)),
				Color = MOSS_DARK,
				Material = Enum.Material.Slate,
			})
		end
		C.light(pivot, TUBE, 18, 0.8)
		local spores = Instance.new("ParticleEmitter")
		spores.Name = "Spores"
		spores.Color = ColorSequence.new(TUBE, TUBE_ALT)
		spores.LightEmission = 0.8
		spores.Size = NumberSequence.new(0.25, 0)
		spores.Lifetime = NumberRange.new(2, 3.5)
		spores.Rate = 6
		spores.Speed = NumberRange.new(0.5, 1.5)
		spores.SpreadAngle = Vector2.new(60, 60)
		spores.Acceleration = Vector3.new(0, 0.6, 0)
		spores.Parent = pivot
	end
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model:SetAttribute("State", "Idle")
	model:SetAttribute("StateSeq", 0)
	model:SetAttribute("CloudRadius", CFG.BaseRadius)
	model:SetAttribute("Broken", 0)
	model.Parent = parent
	CollectionService:AddTag(model, "ChoirMoss")
	return model
end

-- ===== stalks =====

local function brokenCount(e: Enc): number
	local n = 0
	for _, s in e.stalks do
		if s.broken then
			n += 1
		end
	end
	return n
end

local function restoreStalk(s: Stalk)
	s.broken = false
	s.hp = CFG.StalkHealth
	s.part.Transparency = s.orig.Transparency
	s.part.CanQuery = s.orig.CanQuery
	s.part.Material = s.orig.Material
	s.part:SetAttribute("StalkHP", s.hp)
	s.part:SetAttribute("Broken", false)
end

local function adoptStalk(e: Enc, part: BasePart, owned: boolean)
	local s: Stalk = {
		part = part,
		hp = CFG.StalkHealth,
		broken = false,
		breakSeq = 0,
		owned = owned,
		orig = { Transparency = part.Transparency, CanQuery = true, Material = part.Material },
	}
	part.CanQuery = true -- contract: shots hit stalks
	part:SetAttribute("StalkMaxHP", CFG.StalkHealth)
	part:SetAttribute("StalkHP", s.hp)
	part:SetAttribute("Broken", false)
	CollectionService:AddTag(part, STALK_TAG)
	table.insert(e.stalks, s)
	e.byPart[part] = s
end

local function releaseStalks(e: Enc)
	for _, s in e.stalks do
		if s.owned then
			s.part:Destroy()
		elseif s.part.Parent then
			restoreStalk(s)
			s.part:SetAttribute("StalkHP", nil)
			s.part:SetAttribute("StalkMaxHP", nil)
			s.part:SetAttribute("Broken", nil)
			CollectionService:RemoveTag(s.part, STALK_TAG)
		end
	end
	table.clear(e.stalks)
	table.clear(e.byPart)
end

local function breakStalk(e: Enc, s: Stalk, byName: string)
	s.broken = true
	s.hp = 0
	s.breakSeq += 1
	s.part.CanQuery = false -- shots pass through the stump until it regrows
	s.part.Transparency = math.max(s.orig.Transparency, 0.82)
	s.part.Material = Enum.Material.SmoothPlastic
	s.part:SetAttribute("StalkHP", 0)
	s.part:SetAttribute("Broken", true)
	e.model:SetAttribute("Broken", brokenCount(e))
	Net.event("CreatureFx"):FireAllClients(FX.StalkBreak, s.part)
	logLine(string.format("stalk %s broken by %s (%d broken)", s.part.Name, byName, brokenCount(e)))
	local seq = s.breakSeq
	local token = e.token
	task.delay(CFG.StalkRegrowSeconds, function()
		if isLive(token) and s.broken and s.breakSeq == seq and s.part.Parent then
			restoreStalk(s)
			local cur = enc :: Enc
			cur.model:SetAttribute("Broken", brokenCount(cur))
			logLine("stalk " .. s.part.Name .. " regrew")
		end
	end)
end

-- Validated weapon / melee damage on a stalk (WeaponSystem world handler). Consumes hits on live stalks.
local function onWorldHit(instance: Instance, amount: number, shooter: Player?): boolean
	local e = enc
	if e == nil or not instance:IsA("BasePart") then
		return false
	end
	local s = e.byPart[instance :: BasePart]
	if s == nil then
		return false
	end
	if s.broken or not (State.isCombatLive() or e.dev) then
		return true -- the stalk still stops the shot
	end
	if typeof(amount) ~= "number" or amount ~= amount or amount <= 0 or amount == math.huge then
		return true
	end
	if shooter then
		local t = os.clock()
		if t - (shotAt[shooter] or -math.huge) < CFG.StalkShotRate then
			return true
		end
		shotAt[shooter] = t
	end
	s.hp -= math.min(amount, CFG.StalkHealth)
	if s.hp <= 0 then
		breakStalk(e, s, if shooter then shooter.Name else "a bot")
	else
		s.part:SetAttribute("StalkHP", math.floor(s.hp + 0.5))
	end
	return true
end

-- ===== the cloud =====

local function cloudRadius(e: Enc): number
	local broken = brokenCount(e)
	local r = math.max(CFG.MinRadius, CFG.BaseRadius * (1 - CFG.ShrinkPerStalk * broken))
	for _, exit in e.exits do
		local half = math.max(exit.Size.X, exit.Size.Z) / 2
		local limit = C.flatDistance(e.root.Position, exit.Position) - half - CFG.ExitClearance
		r = math.min(r, limit)
	end
	return math.max(r, 3)
end

local function cloud(token: number): string
	local e = enc :: Enc
	local broken = brokenCount(e)
	local radius = cloudRadius(e)
	setState("Swell", CFG.SwellSeconds, { CloudRadius = radius, Broken = broken })
	Net.event("CreatureFx"):FireAllClients(FX.MossSwell, e.model, CFG.SwellSeconds)
	if not waitFor(token, CFG.SwellSeconds) then
		return "cleared"
	end
	local centre = C.floorUnder(e.root.Position + Vector3.new(0, 2, 0))
	local total = CFG.SpreadSeconds + CFG.CloudSeconds
	setState("Cloud", total, { CloudRadius = radius })
	Net.event("CreatureFx"):FireAllClients(FX.MossCloud, e.model, centre, radius, CFG.SpreadSeconds, CFG.CloudSeconds)
	local slowed: { [Model]: boolean } = {}
	local elapsed = 0
	local damageClock = 0
	while elapsed < total do
		local dt = task.wait(CFG.SlowTick)
		elapsed += dt
		damageClock += dt
		if not isLive(token) then
			return "cleared"
		end
		if not State.isCombatLive() then
			break
		end
		local current = radius * math.clamp(elapsed / CFG.SpreadSeconds, 0, 1)
		local doDamage = CFG.CloudDamage > 0 and damageClock >= 1
		if doDamage then
			damageClock = 0
		end
		for _, t in C.livingTargets() do
			if not t.shielded then
				local pos = t.root.Position
				local dy = pos.Y - centre.Y
				if
					C.flatDistance(pos, centre) <= current
					and dy >= -3
					and dy <= CFG.CloudHeight
					and C.insideBox(e.zone, pos)
				then
					StatusSystem.apply(t.model, "Slowed", CFG.SlowRefresh, CFG.SlowFactor)
					slowed[t.model] = true
					if doDamage then
						WeaponSystem.hazardDamage(t.model, CFG.CloudDamage, CFG.DamageSourceId, centre + C.UP)
					end
				end
			end
		end
	end
	e.clouds += 1
	setState("Fade", 0.8)
	local count = 0
	for _ in slowed do
		count += 1
	end
	return string.format("cloud %d: radius %.1f (%d stalks broken), slowed %d", e.clouds, radius, broken, count)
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
		local occupied = #C.targetsIn(e.zone) > 0
		if not occupied then
			if not wasEmpty then
				setState("Idle", 0)
			end
			wasEmpty = true
			task.wait(0.3)
		elseif wasEmpty then
			wasEmpty = false
			waitFor(token, CFG.FirstCloudDelay)
		else
			logLine(cloud(token))
			if isLive(token) then
				setState("Idle", 0)
			end
			waitFor(token, CFG.CloudInterval)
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
	releaseStalks(e)
	if e.devStalks then
		e.devStalks:Destroy()
	end
	e.folder:Destroy()
	table.clear(shotAt)
	logLine("cleared (" .. reason .. ")")
end

local function spawnAt(
	root: BasePart,
	zone: BasePart,
	exits: { BasePart },
	stalkParts: { BasePart },
	arena: Model?,
	dev: boolean,
	extra: Instance?,
	devStalks: Folder?
)
	clear("respawn")
	tokenSeq += 1
	local folder = Instance.new("Folder")
	folder.Name = "ChoirMossEncounter"
	if extra then
		extra.Parent = folder
	end
	local model = buildModel(folder, root.CFrame)
	folder.Parent = MapSystem.runtime
	local e: Enc = {
		token = tokenSeq,
		arena = arena,
		root = root,
		zone = zone,
		exits = exits,
		stalks = {},
		byPart = {},
		folder = folder,
		devStalks = devStalks,
		model = model,
		stateSeq = 0,
		clouds = 0,
		dev = dev,
	}
	enc = e
	for _, p in stalkParts do
		adoptStalk(e, p, devStalks ~= nil)
	end
	task.spawn(runLoop, tokenSeq)
	logLine(string.format("spawned with %d stalks%s", #stalkParts, if dev then " (dev)" else ""))
end

local function spawnFromFolder(folder: Instance, arena: Model)
	local root = C.partIn(folder, "MossRoot")
	local zone = C.partIn(folder, "ChamberZone")
	if not (root and zone) then
		warn("[ChoirMoss] Encounters.ChoirMoss is missing MossRoot or ChamberZone; dormant")
		return
	end
	local exits: { BasePart } = {}
	for _, name in { "Exit1", "Exit2" } do
		local p = C.partIn(folder, name)
		if p then
			table.insert(exits, p)
		end
	end
	local stalkParts: { BasePart } = {}
	local stalks = folder:FindFirstChild("Stalks")
	if stalks then
		for _, p in stalks:GetChildren() do
			if p:IsA("BasePart") then
				table.insert(stalkParts, p)
			end
		end
	end
	spawnAt(root, zone, exits, stalkParts, arena, false, nil, nil)
end

-- ===== dev (Studio only, through DevCommands /cwcreature moss ...) =====

local function devHere(caller: Player?): string
	local root = C.rootOf(if caller then caller.Character else nil)
	if root == nil then
		return "No character"
	end
	local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	look = if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
	local right = look:Cross(C.UP).Unit
	local floor = C.floorUnder(root.Position + look * 16)
	local baseCf = CFrame.lookAt(floor, floor - look)
	local holder = Instance.new("Folder")
	holder.Name = "DevAnchors"
	local anchor = C.part(holder, "MossRoot", { Size = Vector3.new(2, 0.2, 2), CFrame = baseCf, Transparency = 1 })
	local zone = C.part(holder, "ChamberZone", {
		Size = Vector3.new(64, 20, 64),
		CFrame = CFrame.new(floor + Vector3.new(0, 8, 0)),
		Transparency = 1,
	})
	local exits = {
		C.part(holder, "Exit1", { Size = Vector3.new(8, 6, 2), CFrame = CFrame.new(floor - look * 30 + right * 10 + Vector3.new(0, 3, 0)), Transparency = 1 }),
		C.part(holder, "Exit2", { Size = Vector3.new(8, 6, 2), CFrame = CFrame.new(floor - look * 30 - right * 10 + Vector3.new(0, 3, 0)), Transparency = 1 }),
	}
	local devStalks = Instance.new("Folder")
	devStalks.Name = "ChoirMossDevStalks"
	devStalks.Parent = C.targetsFolder() -- shootable: outside the runtime folder
	local stalkParts: { BasePart } = {}
	for i = 1, 3 do
		local a = math.rad(i * 120)
		local pos = floor + Vector3.new(math.cos(a) * 9, 4, math.sin(a) * 9)
		local stalk = C.part(devStalks, "Stalk" .. i, {
			Size = Vector3.new(1.4, 8, 1.4),
			CFrame = CFrame.new(pos),
			Color = Color3.fromRGB(120, 255, 190),
			Material = Enum.Material.Neon,
			CanQuery = true,
		})
		stalk:SetAttribute("StalkId", i)
		C.light(stalk, Color3.fromRGB(120, 255, 190), 14, 0.9)
		table.insert(stalkParts, stalk)
	end
	spawnAt(anchor, zone, exits, stalkParts, C.arenaModel(), true, holder, devStalks)
	return "Test Choir Moss 16 studs ahead with 3 stalks (clouds only while combat is live)"
end

local function describe(): string
	local e = enc
	local head = if e == nil
		then "dormant (no Encounters.ChoirMoss in the active arena, or no live round)"
		else string.format(
			"state=%s clouds=%d broken=%d/%d nextRadius=%.1f dev=%s inChamber=%d",
			tostring(e.model:GetAttribute("State")),
			e.clouds,
			brokenCount(e),
			#e.stalks,
			cloudRadius(e),
			tostring(e.dev),
			#C.targetsIn(e.zone)
		)
	return head .. " | log:\n  " .. table.concat(logLines, "\n  ")
end

function ChoirMossSystem.dev(caller: Player?, args: { string }): string
	local sub = string.lower(args[1] or "state")
	if sub == "state" then
		return describe()
	elseif sub == "here" or (sub == "spawn" and string.lower(args[2] or "") == "here") then
		return devHere(caller)
	elseif sub == "spawn" then
		clear("dev respawn")
		local folder = C.anchorFolder("ChoirMoss")
		local arena = C.arenaModel()
		if folder == nil or arena == nil then
			return "No Encounters.ChoirMoss in the active arena (use: spawn here)"
		end
		spawnFromFolder(folder, arena)
		return "Respawned on the arena anchors"
	elseif sub == "fire" then
		local e = enc
		if e == nil then
			return "No moss (use /cwcreature moss spawn here)"
		end
		local token = e.token
		task.spawn(function()
			logLine("dev fire: " .. cloud(token))
		end)
		return "Cloud started (slows only while combat is live)"
	elseif sub == "break" then
		local e = enc
		if e == nil then
			return "No moss"
		end
		for _, s in e.stalks do
			if not s.broken then
				breakStalk(e, s, "dev")
				return "Broke " .. s.part.Name
			end
		end
		return "Every stalk is already broken"
	elseif sub == "clear" then
		clear("dev")
		return "Cleared"
	end
	return "Usage: /cwcreature moss [state | spawn [here] | fire | break | clear]"
end

function ChoirMossSystem.reset()
	clear("reset")
end

function ChoirMossSystem.init()
	C.registerKiller(CFG.DamageSourceId, CFG.DisplayName)
	WeaponSystem.addWorldHandler(onWorldHit)
	refresh = C.bindLifecycle({
		folderName = "ChoirMoss",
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
	game:GetService("Players").PlayerRemoving:Connect(function(player: Player)
		shotAt[player] = nil
	end)
end

function ChoirMossSystem.start()
	refresh()
end

return ChoirMossSystem
