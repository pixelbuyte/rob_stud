--!strict
-- [Creatures] Cloister Husk: the tall stone guardian of Ashwater's Husk Hall (docs/blackline/CREATURES.md).
--
-- Anchors (active arena): <Arena>.Encounters.CloisterHusk
--   HuskSpawn  where it stands (LookVector = facing)
--   RoomZone   axis-aligned box over the hall (the fight volume)
--   DodgeLane  floor strip beside the slam line: always safe
--   SlamLine   floor strip the shockwave runs along (LookVector = slam direction, Size.Z = length, Size.X = width)
-- No folder in the active arena: dormant. Tuning: src/shared/Encounters/CreatureConfig.luau (Husk).
--
-- Optional fight, one mechanic, server-authoritative: STONE SERMON.
--   While combat is live and a living combatant is inside RoomZone:
--     Rear     arms up, the slam line is painted (RearSeconds: the clear wind-up)
--     Slam     a straight shockwave runs the length of SlamLine in SlamTravelSeconds. Anyone on the line (width
--              + SlamWidthPad, floor-2 .. floor+SlamHitHeight) takes SlamDamage through WeaponSystem.hazardDamage
--              once. Anyone inside DodgeLane's footprint is never hit.
--     Recover  the CHEST WEAK POINT glows (WeakOpen): hits on it take WeakPointScale x damage
--     Cooldown then the next Rear.
--   Health: BaseHealth + PerExtraPlayer per deployed human after the first (capped), re-measured when the
--   first fighter walks in. Body hits take BodyDamageScale; the closed chest takes ArmoredChestScale.
--   Shots and melee reach it through WeaponSystem's world handler (its hitboxes live in Workspace.CreatureTargets,
--   outside the runtime folder). Bots' bullets count too.
--   Defeat: it crumbles (Crumbled), stays down for the rest of the round and respawns next round.
--   Downed players, spectators and HQ players are never hit (not in the target list); spawn shields hold.
--
-- Model (one Model, VisualKit "cloister_husk"; ServerStorage.CrosswireCreatures.cloister_husk replaces the
-- placeholder visuals and is welded to Torso, so the same animation still drives it):
--   Root (anchored, PrimaryPart) -> Motor6D "BodyJoint" -> Torso -> Motor6D "ArmLJoint" / "ArmRJoint" -> ArmL / ArmR
--   ChestCrack (Neon, PointLight "WeakGlow"), Hitbox + WeakPoint (anchored, CanQuery on: the only shootable parts)
-- Replicated (CreatureFxController): tag "CloisterHusk"; attributes VisualKit, DisplayName, State, StateSeq,
-- StateEndsAt, StateDuration, Health, MaxHealth, WeakOpen, HitSeq, SlamFrom, SlamTo, SlamWidth;
-- remote CreatureFx "HuskSlam" / "HuskCrumble".

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local CreatureConfig = require(Shared.Encounters.CreatureConfig)
local WeaponSystem = require(script.Parent.WeaponSystem)
local C = require(script.Parent.CreatureCommon)

local CFG = CreatureConfig.Husk
local FX = CreatureConfig.Fx
local UP = C.UP

local CloisterHuskSystem = {}

type Enc = {
	token: number,
	arena: Model?,
	spawn: BasePart,
	zone: BasePart,
	dodge: BasePart?,
	line: BasePart,
	holder: Folder?, -- dev anchors
	model: Model,
	hitboxes: { BasePart },
	health: number,
	maxHealth: number,
	weakOpen: boolean,
	defeated: boolean,
	engaged: boolean,
	stateSeq: number,
	hitSeq: number,
	lastFlinch: number,
	slams: number,
	damage: { [string]: number },
	dev: boolean,
}

local enc: Enc? = nil
local tokenSeq = 0
local logLines: { string } = {}
local refresh: () -> () = function() end

local function logLine(text: string)
	print("[CloisterHusk] " .. text)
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

local function healthFor(): number
	local humans = C.deployedHumans()
	return math.min(CFG.MaxHealth, CFG.BaseHealth + CFG.PerExtraPlayer * math.max(0, humans - 1))
end

-- ===== model =====

local STONE = Color3.fromRGB(122, 116, 108)
local STONE_DARK = Color3.fromRGB(78, 72, 68)
local ROBE = Color3.fromRGB(92, 84, 80)
local CRACK = Color3.fromRGB(255, 150, 60)

local function visualPart(parent: Instance, name: string, size: Vector3, color: Color3, material: Enum.Material, shape: Enum.PartType?): BasePart
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = material
	if shape then
		p.Shape = shape
	end
	p.Anchored = false
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function weldTo(base: BasePart, part: BasePart, offset: CFrame)
	part.CFrame = base.CFrame * offset
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = base
	weld.Part1 = part
	weld.Parent = part
end

local function motor(name: string, part0: BasePart, part1: BasePart, c0: CFrame, c1: CFrame): Motor6D
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = part0
	m.Part1 = part1
	m.C0 = c0
	m.C1 = c1
	m.Parent = part0
	part1.CFrame = part0.CFrame * c0 * c1:Inverse()
	return m
end

-- Builds the husk at `pivot` (ground point, facing LookVector). Returns the model and its hitboxes.
local function buildModel(pivot: CFrame): (Model, { BasePart })
	local model = Instance.new("Model")
	model.Name = "CloisterHusk"
	model:SetAttribute("VisualKit", CFG.VisualKit)
	model:SetAttribute("DisplayName", CFG.DisplayName)

	local root = Instance.new("Part")
	root.Name = "Root"
	root.Size = Vector3.new(1, 1, 1)
	root.Transparency = 1
	root.Anchored = true
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.CFrame = pivot
	root.Parent = model
	model.PrimaryPart = root

	local visual = Instance.new("Model")
	visual.Name = "Visual"
	visual.Parent = model

	-- Torso pivots at the hips (Y 5.5) so a rear-up leans the whole upper body back.
	local torso = visualPart(visual, "Torso", Vector3.new(5, 6, 3), ROBE, Enum.Material.Slate)
	motor("BodyJoint", root, torso, CFrame.new(0, 5.5, 0), CFrame.new(0, -3, 0))
	local armL = visualPart(visual, "ArmL", Vector3.new(1.6, 6.4, 1.6), STONE, Enum.Material.Rock)
	local armR = visualPart(visual, "ArmR", Vector3.new(1.6, 6.4, 1.6), STONE, Enum.Material.Rock)
	motor("ArmLJoint", torso, armL, CFrame.new(-3.3, 2.4, 0), CFrame.new(0, 2.8, 0))
	motor("ArmRJoint", torso, armR, CFrame.new(3.3, 2.4, 0), CFrame.new(0, 2.8, 0))

	local imported = C.importVisual(CFG.VisualKit, pivot, visual, torso)
	if imported then
		torso.Transparency = 1
		armL.Transparency = 1
		armR.Transparency = 1
	else
		-- Long robe down to the floor (welded to Root: the hem stays planted while the torso rears).
		local robe = visualPart(visual, "Robe", Vector3.new(5.6, 5.6, 3.8), ROBE, Enum.Material.Slate)
		weldTo(root, robe, CFrame.new(0, 2.8, 0))
		local hem = visualPart(visual, "Hem", Vector3.new(6.4, 1, 4.4), STONE_DARK, Enum.Material.Slate)
		weldTo(root, hem, CFrame.new(0, 0.5, 0))
		-- Hood and a hollow face.
		local hood = visualPart(visual, "Hood", Vector3.new(3.6, 3.6, 3.6), ROBE, Enum.Material.Slate, Enum.PartType.Ball)
		weldTo(torso, hood, CFrame.new(0, 4.4, 0.2))
		local face = visualPart(visual, "Face", Vector3.new(2, 2.2, 0.4), Color3.fromRGB(20, 18, 18), Enum.Material.Basalt)
		weldTo(torso, face, CFrame.new(0, 4.2, -1.55))
		for _, x in { -0.45, 0.45 } do
			local eye = visualPart(visual, "Eye", Vector3.new(0.35, 0.25, 0.1), CRACK, Enum.Material.Neon)
			weldTo(torso, eye, CFrame.new(x, 4.4, -1.78))
		end
		-- Shoulder slabs and stone fists.
		for _, x in { -1, 1 } do
			local pad = visualPart(visual, "Shoulder", Vector3.new(2.4, 1.2, 3.4), STONE_DARK, Enum.Material.Rock)
			weldTo(torso, pad, CFrame.new(x * 3, 3.1, 0))
		end
		for _, arm in { armL, armR } do
			local fist = visualPart(visual, "Fist", Vector3.new(2.4, 2.2, 2.4), STONE_DARK, Enum.Material.Rock)
			weldTo(arm, fist, CFrame.new(0, -3.6, 0))
		end
		-- Rope belt and hanging prayer beads.
		local belt = visualPart(visual, "Belt", Vector3.new(5.2, 0.5, 3.2), Color3.fromRGB(60, 44, 32), Enum.Material.Fabric)
		weldTo(torso, belt, CFrame.new(0, -2.4, 0))
		-- Moss and soot streaks.
		for i = 1, 4 do
			local streak = visualPart(visual, "Soot", Vector3.new(0.6, 2.4, 0.1), Color3.fromRGB(40, 36, 34), Enum.Material.Slate)
			weldTo(torso, streak, CFrame.new(-1.8 + i * 0.8, 0.4, -1.52) * CFrame.Angles(0, 0, math.rad(i * 9 - 20)))
		end
	end
	-- Chest crack: the weak point's visible glow (kept with an imported mesh too).
	local crack = visualPart(visual, "ChestCrack", Vector3.new(1.6, 2.2, 0.3), CRACK, Enum.Material.Neon)
	weldTo(torso, crack, CFrame.new(0, 1.2, -1.6) * CFrame.Angles(0, 0, math.rad(12)))
	crack.Transparency = 0.35
	local glow = C.light(crack, CRACK, 10, 0.6)
	glow.Name = "WeakGlow"

	-- Hitboxes: anchored, invisible, CanQuery on. The weak point sits just in front of the body box.
	local hitboxes: { BasePart } = {}
	local function hitbox(name: string, size: Vector3, offset: CFrame)
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.Transparency = 1
		p.Anchored = true
		p.CanCollide = false
		p.CanTouch = false
		p.CanQuery = true
		p.CFrame = pivot * offset
		p.Parent = model
		table.insert(hitboxes, p)
	end
	hitbox("Hitbox", Vector3.new(6.5, 13.5, 4.2), CFrame.new(0, 6.75, 0))
	hitbox("WeakPoint", Vector3.new(2.8, 3, 1.2), CFrame.new(0, 8.6, -2.4))
	-- Solid stone: players and bots can't walk through the body (off again when it crumbles).
	hitboxes[1].CanCollide = true

	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model:SetAttribute("State", "Idle")
	model:SetAttribute("StateSeq", 0)
	model:SetAttribute("WeakOpen", false)
	model:SetAttribute("HitSeq", 0)
	return model, hitboxes
end

-- ===== the slam =====

local function lineEnds(e: Enc): (Vector3, Vector3, Vector3, number, number)
	local cf = e.line.CFrame
	local dir = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
	dir = if dir.Magnitude > 0.01 then dir.Unit else Vector3.new(0, 0, -1)
	local length = e.line.Size.Z
	local from = e.line.Position - dir * length / 2
	local to = e.line.Position + dir * length / 2
	return from, to, dir, length, e.line.Size.X
end

-- True when `p` stands over DodgeLane's footprint (X / Z of the box, any height).
local function inDodge(e: Enc, p: Vector3): boolean
	local d = e.dodge
	if d == nil then
		return false
	end
	local rel = d.CFrame:PointToObjectSpace(p)
	return math.abs(rel.X) <= d.Size.X / 2 and math.abs(rel.Z) <= d.Size.Z / 2
end

local function slam(token: number): string
	local e = enc :: Enc
	if e.defeated then
		return "defeated"
	end
	local from, to, dir, length, width = lineEnds(e)
	setState("Rear", CFG.RearSeconds, { SlamFrom = from, SlamTo = to, SlamWidth = width })
	if not waitFor(token, CFG.RearSeconds) or e.defeated then
		return "interrupted"
	end
	setState("Slam", CFG.SlamTravelSeconds)
	Net.event("CreatureFx"):FireAllClients(FX.HuskSlam, e.model, from, to, width, CFG.SlamTravelSeconds)
	local hit: { [Model]: boolean } = {}
	local caught = 0
	local elapsed = 0
	local floorY = e.line.Position.Y
	while elapsed < CFG.SlamTravelSeconds + 0.05 do
		elapsed += task.wait(0.03)
		if not isLive(token) then
			return "cleared"
		end
		local reach = length * math.clamp(elapsed / CFG.SlamTravelSeconds, 0, 1)
		for _, t in C.livingTargets() do
			if not hit[t.model] then
				local p = t.root.Position
				local rel = p - from
				local along = rel.X * dir.X + rel.Z * dir.Z
				local side = math.abs(rel.X * dir.Z - rel.Z * dir.X)
				local dy = p.Y - floorY
				if
					along >= 0
					and along <= reach
					and side <= width / 2 + CFG.SlamWidthPad
					and dy >= -2
					and dy <= CFG.SlamHitHeight
					and not inDodge(e, p)
				then
					hit[t.model] = true
					local at = from + dir * along + UP
					if WeaponSystem.hazardDamage(t.model, CFG.SlamDamage, CFG.DamageSourceId, at) then
						caught += 1
					end
				end
			end
		end
	end
	e.slams += 1
	if e.defeated then
		return string.format("slam %d hit %d (husk fell)", e.slams, caught)
	end
	e.weakOpen = true
	setState("Recover", CFG.RecoverSeconds, { WeakOpen = true })
	waitFor(token, CFG.RecoverSeconds)
	local cur = enc
	if cur and cur.token == token then
		cur.weakOpen = false
		cur.model:SetAttribute("WeakOpen", false)
	end
	return string.format("slam %d hit %d", e.slams, caught)
end

local function runLoop(token: number)
	local wasEmpty = true
	while isLive(token) do
		local e = enc :: Enc
		if e.defeated or not (CFG.Enabled and State.isCombatLive()) then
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
			task.wait(CFG.TickSeconds)
		elseif wasEmpty then
			wasEmpty = false
			if not e.engaged then
				-- First fighter in: size the health to the lobby (no damage taken yet).
				e.engaged = true
				if e.health >= e.maxHealth then
					e.maxHealth = healthFor()
					e.health = e.maxHealth
					e.model:SetAttribute("MaxHealth", e.maxHealth)
					e.model:SetAttribute("Health", e.health)
				end
			end
			setState("Alert", 0.6)
			waitFor(token, CFG.FirstSlamDelay)
		else
			logLine(slam(token))
			local cur = enc
			if cur and cur.token == token and not cur.defeated then
				setState("Idle", 0)
			end
			waitFor(token, CFG.Cooldown)
		end
	end
end

-- ===== damage =====

local function teamLabel(team: string): string
	return if team == "Teal" then "Blue" elseif team == "Amber" then "Red" else team
end

local function defeat(e: Enc)
	if e.defeated then
		return
	end
	e.defeated = true
	e.weakOpen = false
	for _, hb in e.hitboxes do
		hb.CanQuery = false
		hb.CanCollide = false
	end
	setState("Crumbled", CFG.CrumbleSeconds, { WeakOpen = false, Health = 0 })
	Net.event("CreatureFx"):FireAllClients(FX.HuskCrumble, e.model)
	local best, bestDamage = nil :: string?, 0
	for team, amount in e.damage do
		if amount > bestDamage then
			best, bestDamage = team, amount
		end
	end
	local text = if best
		then string.format("The Cloister Husk crumbles! %s team dealt the most damage.", teamLabel(best))
		else "The Cloister Husk crumbles!"
	for _, p in Players:GetPlayers() do
		if TeamUtil.teamOf(p) ~= nil then
			Net.event("FlowNotice"):FireClient(p, "CreatureDown", text)
		end
	end
	logLine("defeated (" .. text .. ")")
end

-- Validated weapon / melee damage on the hitboxes (WeaponSystem world handler).
local function onWorldHit(instance: Instance, amount: number, shooter: Player?, botModel: Model?): boolean
	local e = enc
	if e == nil or not instance:IsDescendantOf(e.model) then
		return false
	end
	if e.defeated or not (State.isCombatLive() or e.dev) then
		return true -- the stone still stops the shot
	end
	if typeof(amount) ~= "number" or amount ~= amount or amount <= 0 or amount == math.huge then
		return true
	end
	local scale = if instance.Name == "WeakPoint"
		then (if e.weakOpen then CFG.WeakPointScale else CFG.ArmoredChestScale)
		else CFG.BodyDamageScale
	local dealt = math.min(e.health, amount * scale)
	e.health -= dealt
	e.model:SetAttribute("Health", math.max(0, math.floor(e.health + 0.5)))
	-- Damage credit by team: the player's team, or a shooting bot's CrosswireTeam (bots fight for a side too).
	local team: string? = if shooter then TeamUtil.teamOf(shooter) else nil
	if team == nil and botModel then
		local attr = botModel:GetAttribute("CrosswireTeam")
		team = if typeof(attr) == "string" then attr else nil
	end
	if team then
		e.damage[team] = (e.damage[team] or 0) + dealt
	end
	local t = os.clock()
	if t - e.lastFlinch >= 0.1 then
		e.lastFlinch = t
		e.hitSeq += 1
		e.model:SetAttribute("HitSeq", e.hitSeq)
		e.model:SetAttribute("LastHitWeak", instance.Name == "WeakPoint" and e.weakOpen)
	end
	if e.health <= 0 then
		defeat(e)
	end
	return true
end

-- ===== lifecycle =====

local function clear(reason: string)
	local e = enc
	if e == nil then
		return
	end
	enc = nil
	e.model:Destroy()
	if e.holder then
		e.holder:Destroy()
	end
	logLine("cleared (" .. reason .. ")")
end

local function spawnAt(spawnPart: BasePart, zone: BasePart, dodge: BasePart?, line: BasePart, arena: Model?, dev: boolean, holder: Folder?)
	clear("respawn")
	tokenSeq += 1
	local look = Vector3.new(spawnPart.CFrame.LookVector.X, 0, spawnPart.CFrame.LookVector.Z)
	look = if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
	local ground = C.floorUnder(spawnPart.Position + Vector3.new(0, 1, 0), 8)
	local pivot = CFrame.lookAt(ground, ground + look)
	local model, hitboxes = buildModel(pivot)
	local maxHealth = healthFor()
	model:SetAttribute("MaxHealth", maxHealth)
	model:SetAttribute("Health", maxHealth)
	if dodge then
		-- the client paints the SAFE lane during the wind-up
		model:SetAttribute("DodgeCFrame", dodge.CFrame)
		model:SetAttribute("DodgeSize", dodge.Size)
	end
	model.Parent = C.targetsFolder() -- shootable: never inside MapSystem.runtime
	CollectionService:AddTag(model, "CloisterHusk")
	enc = {
		token = tokenSeq,
		arena = arena,
		spawn = spawnPart,
		zone = zone,
		dodge = dodge,
		line = line,
		holder = holder,
		model = model,
		hitboxes = hitboxes,
		health = maxHealth,
		maxHealth = maxHealth,
		weakOpen = false,
		defeated = false,
		engaged = false,
		stateSeq = 0,
		hitSeq = 0,
		lastFlinch = 0,
		slams = 0,
		damage = {},
		dev = dev,
	}
	task.spawn(runLoop, tokenSeq)
	logLine(string.format("spawned (%d hp)%s", maxHealth, if dev then " (dev)" else ""))
end

local function spawnFromFolder(folder: Instance, arena: Model)
	local spawnPart = C.partIn(folder, "HuskSpawn")
	local zone = C.partIn(folder, "RoomZone")
	local line = C.partIn(folder, "SlamLine")
	if not (spawnPart and zone and line) then
		warn("[CloisterHusk] Encounters.CloisterHusk is missing HuskSpawn, RoomZone or SlamLine; dormant")
		return
	end
	spawnAt(spawnPart, zone, C.partIn(folder, "DodgeLane"), line, arena, false, nil)
end

-- ===== dev (Studio only: /cwcreature husk ..., /cwhusk slam | hp <n>) =====

local function devHere(caller: Player?): string
	local root = C.rootOf(if caller then caller.Character else nil)
	if root == nil then
		return "No character"
	end
	local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	look = if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
	local right = look:Cross(UP).Unit
	local huskAt = C.floorUnder(root.Position + look * 26)
	local holder = Instance.new("Folder")
	holder.Name = "CloisterHuskDevAnchors"
	-- The husk faces the caller; the slam line runs from its feet through where the caller stands.
	local spawnPart = C.part(holder, "HuskSpawn", {
		Size = Vector3.new(4, 0.2, 4),
		CFrame = CFrame.lookAt(huskAt, huskAt - look),
		Transparency = 1,
	})
	local lineCentre = huskAt - look * 23 + Vector3.new(0, 0.1, 0)
	local line = C.part(holder, "SlamLine", {
		Size = Vector3.new(6, 0.2, 40),
		CFrame = CFrame.lookAt(lineCentre, lineCentre - look),
		Transparency = 1,
	})
	local dodgeCentre = lineCentre + right * 8
	local dodge = C.part(holder, "DodgeLane", {
		Size = Vector3.new(6, 0.2, 40),
		CFrame = CFrame.lookAt(dodgeCentre, dodgeCentre - look),
		Transparency = 1,
	})
	local zone = C.part(holder, "RoomZone", {
		Size = Vector3.new(64, 24, 64),
		CFrame = CFrame.new(huskAt - look * 18 + Vector3.new(0, 10, 0)),
		Transparency = 1,
	})
	holder.Parent = workspace -- not shot-queryable (every marker has CanQuery off)
	spawnAt(spawnPart, zone, dodge, line, C.arenaModel(), true, holder)
	return "Test Cloister Husk 26 studs ahead; you stand on its slam line, the dodge lane is 8 studs to your right"
end

local function describe(): string
	local e = enc
	local head = if e == nil
		then "dormant (no Encounters.CloisterHusk in the active arena, or no live round)"
		else string.format(
			"state=%s hp=%d/%d weakOpen=%s defeated=%s slams=%d dev=%s inRoom=%d dmg Teal=%d Amber=%d",
			tostring(e.model:GetAttribute("State")),
			math.floor(e.health + 0.5),
			e.maxHealth,
			tostring(e.weakOpen),
			tostring(e.defeated),
			e.slams,
			tostring(e.dev),
			#C.targetsIn(e.zone),
			math.floor((e.damage.Teal or 0) + 0.5),
			math.floor((e.damage.Amber or 0) + 0.5)
		)
	return head .. " | log:\n  " .. table.concat(logLines, "\n  ")
end

local function devSlam(): string
	local e = enc
	if e == nil then
		return "No husk (use /cwcreature husk spawn here)"
	end
	if e.defeated then
		return "The husk is down for this round (/cwcreature husk spawn to respawn it)"
	end
	local token = e.token
	task.spawn(function()
		logLine("dev slam: " .. slam(token))
	end)
	return "Slam started (damage only lands while combat is live)"
end

function CloisterHuskSystem.dev(caller: Player?, args: { string }): string
	local sub = string.lower(args[1] or "state")
	if sub == "state" then
		return describe()
	elseif sub == "here" or (sub == "spawn" and string.lower(args[2] or "") == "here") then
		return devHere(caller)
	elseif sub == "spawn" then
		clear("dev respawn")
		local folder = C.anchorFolder("CloisterHusk")
		local arena = C.arenaModel()
		if folder == nil or arena == nil then
			return "No Encounters.CloisterHusk in the active arena (use: spawn here)"
		end
		spawnFromFolder(folder, arena)
		return "Respawned on the arena anchors"
	elseif sub == "fire" or sub == "slam" then
		return devSlam()
	elseif sub == "hp" then
		local e = enc
		local n = tonumber(args[2] or "")
		if e == nil then
			return "No husk"
		end
		if n == nil or n ~= n or n < 0 or n == math.huge then
			return "Usage: hp <n>"
		end
		if n <= 0 then
			e.health = 0
			defeat(e)
			return "Husk defeated"
		end
		e.health = math.min(n, e.maxHealth)
		e.engaged = true -- keep the dev value (no health re-measure on first entry)
		e.model:SetAttribute("Health", math.floor(e.health + 0.5))
		return string.format("Husk hp %d/%d", math.floor(e.health + 0.5), e.maxHealth)
	elseif sub == "clear" then
		clear("dev")
		return "Cleared"
	end
	return "Usage: /cwcreature husk [state | spawn [here] | fire | clear]   /cwhusk [slam | hp <n> | state]"
end

function CloisterHuskSystem.reset()
	clear("reset")
end

function CloisterHuskSystem.init()
	C.registerKiller(CFG.DamageSourceId, CFG.DisplayName)
	WeaponSystem.addWorldHandler(onWorldHit)
	refresh = C.bindLifecycle({
		folderName = "CloisterHusk",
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

function CloisterHuskSystem.start()
	refresh()
end

return CloisterHuskSystem
