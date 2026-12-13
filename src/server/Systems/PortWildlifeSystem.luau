--!strict
local Shared = game:GetService("ReplicatedStorage").CrosswireShared
local Players = game:GetService("Players")
local State = require(Shared.State)
local Team = require(Shared.Util.TeamUtil)
local Map = require(script.Parent.MapSystem)
local Arena = require(script.Parent.ArenaSystem)
local Damage = require(script.Parent.WeaponSystem)
local Data = require(script.Parent.DataService)
local cfg = require(Shared.PortWildlife)
local Models = require(Shared.PortFauna)
local Motion = require(Shared.PortMotion)
-- [Cinematic] Companion skills (double bite, horn toss, ring trap, ground slam, volcano drop).
local Net = require(Shared.Net)
local CinematicConfig = require(Shared.CinematicConfig)
local Gate = require(script.Parent.Parent.Creator.Gate) -- non-counting companion skills
local BuildingCut = require(script.Parent.Parent.Creator.BuildingCut) -- the slam cracks buildings
local SK = require(Shared.Config).CompanionSkills
local Status = require(script.Parent.StatusSystem) -- [Cinematic] Frost Fang slow, Moon Howl haste
local System = {}
local pets: { [string]: Model } = {}
local owners: { [string]: Player } = {}
local ride: BasePart? = nil
local caught: { body: BasePart, model: Model, origin: CFrame, time: number }? = nil
local used = false
local visionAt, poisonAt = 0, 0
local climbStart: { time: number, pos: Vector3 }? = nil
local rope: TrussPart? = nil
type Record = { hp: number, lives: number, ready: number, seconds: number }
local ledgers: { [number]: { [string]: Record } } = {}
local function record(uid: number, id: string): Record
	local petsForPlayer = ledgers[uid]
	if not petsForPlayer then
		petsForPlayer = {}
		ledgers[uid] = petsForPlayer
	end
	local entry = petsForPlayer[id]
	if not entry then
		entry = { hp = cfg.Health[id], lives = cfg.Lives, ready = 0, seconds = 0 }
		petsForPlayer[id] = entry
	end
	return entry
end
local function lose(entry: Record, amount: number, now: number): boolean
	if entry.lives <= 0 or now < entry.ready or amount <= 0 or amount ~= amount or amount == math.huge then
		return false
	end
	entry.hp = math.max(0, entry.hp - amount)
	if entry.hp > 0 then
		return false
	end
	entry.lives -= 1
	entry.ready = now + cfg.Respawn
	return true
end
local function level(p: Player, id: string): number
	local xp = p:GetAttribute("PetXP_" .. id) or 0
	return cfg.level(xp)
end
local function scale(p: Player, id: string): number
	return 1 + (level(p, id) - 1) * cfg.Upgrade
end
local function effect(a: Vector3, b: Vector3, color: Color3, width: number)
	local length = (a - b).Magnitude
	if length < 0.01 then
		return
	end
	local beam = Instance.new("Part")
	beam.Name = "CompanionFX"
	beam.Anchored, beam.CanCollide, beam.CanTouch, beam.CanQuery = true, false, false, false
	beam.Color, beam.Material = color, Enum.Material.Neon
	beam.Size = Vector3.new(width, width, length)
	beam.CFrame = CFrame.lookAt((a + b) * 0.5, b)
	beam.Parent = workspace
	game:GetService("Debris"):AddItem(beam, cfg.EffectTime)
end
local gazeAt, stompAt = 0, 0
local manual = false
local command = false
local function tally(p: Player, id: string, m: Model, dt: number)
	local entry = record(p.UserId, id)
	entry.seconds += dt
	if entry.seconds >= cfg.XPInterval and level(p, id) < 3 then
		entry.seconds -= cfg.XPInterval
		Data.update(p, function(profile: any)
			profile.petXP[id] = math.min(cfg.Level3, (profile.petXP[id] or 0) + cfg.XPInterval)
		end)
	end
	local status = string.format("%s  LV %d  |  %d HP  |  %d lives", id, level(p, id), math.ceil(entry.hp), entry.lives)
	if m:GetAttribute("Status") ~= status then
		m:SetAttribute("Status", status)
		p:SetAttribute("CompanionStatus", status)
		local plate = m:FindFirstChild("Plate")
		if plate then
			(plate:FindFirstChild("Text") :: TextLabel).Text = status
		end
	end
end
local function retract()
	if rope then
		rope:Destroy()
	end
	rope = nil
	climbStart = nil
end
local function drop()
	local c = caught
	caught = nil
	if c and c.body.Parent then
		c.body.CFrame = c.origin
		c.body.Anchored = false
	end
end
local began = 0
local nextScan, nextCharge = 0, 0
local nextScout = 0
local previous = 0
local wolf: Vector3? = nil
-- [Cinematic] Set by the companion skills block below (clear() is defined before it): lets every held
-- victim go and resets the skill cooldowns.
local resetSkills: () -> () = function() end
local function root(p: Player?): BasePart?
	if not p or p.Parent ~= Players or p:GetAttribute("FlowState") ~= "InMatch" then
		return nil
	end
	local c = p.Character
	local h = c and c:FindFirstChildOfClass("Humanoid")
	local r = c and c:FindFirstChild("HumanoidRootPart")
	if h and h.Health > 0 and not h.Sit and r and r:IsA("BasePart") then
		return r
	end
	return nil
end
local function release()
	local r = ride
	ride = nil
	if r and r.Parent then
		r.CFrame = CFrame.new(cfg.Perch + Vector3.new(0, 2, 0))
		r.Anchored = false
	end
end
local function clear(keepLives: boolean?)
	if not keepLives then
		table.clear(ledgers)
	end
	for _, player in Players:GetPlayers() do
		player:SetAttribute("CompanionStatus", nil)
	end
	manual = false
	command = false
	gazeAt = 0
	stompAt = 0
	resetSkills() -- [Cinematic] held victims go back where the hold began, unanchored
	drop()
	retract()
	used = false
	visionAt, poisonAt = 0, 0
	release()
	for _, m in pets do
		m:Destroy()
	end
	table.clear(pets)
	table.clear(owners)
	wolf = nil
	nextScan, nextCharge, previous, nextScout = 0, 0, 0, 0
end
local function live()
	local phase = State.get("Phase")
	return (phase == "Active" or phase == "SuddenDeath") and Arena.active().id == "Breakwater"
end
local function spawnAll()
	began = os.clock()
	for _, id in cfg.Names do
		local m = Models.create(id, game:GetService("ServerStorage"):FindFirstChild("PortFauna"))
		if m:FindFirstChild("Body") then m:SetAttribute("PortSpecies",id) end
		local body = assert(m.PrimaryPart)
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "Bond"
		prompt.ObjectText = id
		prompt.ActionText = if id == "Aerie" then "Ride one flight" else "Tame for round"
		prompt.MaxActivationDistance = cfg.Reach
		prompt.HoldDuration = cfg.Hold
		prompt.Parent = body
		local function bond(player: Player, board: boolean)
			local r = root(player)
			if not live() or not r or r.Anchored or not prompt.Enabled or owners[id] or pets[id] ~= m then
				return
			end
			if (body.Position - r.Position).Magnitude > cfg.Reach then
				return
			end
			for _, owner in owners do
				if owner == player then
					return
				end
			end
			local entry = record(player.UserId, id)
			if entry.lives <= 0 or os.clock() < entry.ready or m.Parent ~= workspace then
				return
			end
			if entry.hp <= 0 then
				entry.hp = cfg.Health[id]
			end
			if id == "Aerie" then
				local _, _, landed = Motion.sample(id, os.clock() - began)
				if not landed then
					return
				end
				if board then
					r.Anchored = true
					ride = r
				end
			end
			m:SetAttribute("Status", nil)
			owners[id] = player
			m:SetAttribute("Tamer", player.UserId)
			prompt.Enabled = false
		end
		prompt.Triggered:Connect(function(player)
			bond(player, true)
		end)
		if id == "Aerie" then
			local attack = prompt:Clone()
			attack.Name = "SkySlam"
			attack.ActionText = "Scout and slam"
			attack.KeyboardKeyCode = Enum.KeyCode.F
			attack.GamepadKeyCode = Enum.KeyCode.ButtonY
			attack.UIOffset = Vector2.new(0, 80)
			attack.Parent = body
			attack.Triggered:Connect(function(player)
				bond(player, false)
			end)
		end
		local plate = Instance.new("BillboardGui")
		plate.Name = "Plate"
		plate.Size = UDim2.fromOffset(238, 24)
		plate.StudsOffset = Vector3.new(0, 4, 0)
		plate.MaxDistance = cfg.Radius
		plate.Adornee = body
		plate.Enabled = false
		plate.Parent = m
		local label = Instance.new("TextLabel")
		label.Name = "Text"
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 0.2
		label.BackgroundColor3 = Color3.fromRGB(16, 21, 29)
		label.TextColor3 = Color3.fromRGB(119, 242, 214)
		label.TextSize = 13
		label.Font = Enum.Font.GothamBold
		label.Parent = plate
		if id == "Cairn" then
			for i, name in { "Toggle aim mode", "Fire violet gaze" } do
				local button = prompt:Clone()
				button.Name = if i == 1 then "Mode" else "Fire"
				button.ActionText = name
				button.KeyboardKeyCode = if i == 1 then Enum.KeyCode.E else Enum.KeyCode.F
				button.GamepadKeyCode = if i == 1 then Enum.KeyCode.ButtonX else Enum.KeyCode.ButtonY
				button.MaxActivationDistance = cfg.CommandRange
				button.UIOffset = Vector2.new(0, (i - 1) * 80)
				button.Enabled = false
				button.Parent = body
				button.Triggered:Connect(function(p)
					local r = root(p)
					if
						not live()
						or owners[id] ~= p
						or not r
						or (body.Position - r.Position).Magnitude > cfg.CommandRange
						or not button.Enabled
					then
						return
					end
					if i == 1 then
						manual = not manual
						command = false
					elseif manual then
						command = true
					end
				end)
			end
		end
		pets[id] = m
		m:PivotTo((Motion.sample(id, 0)))
		m.Parent = workspace
	end
end
local function mark(m: Model, owner: Player)
	local gui = owner:FindFirstChildOfClass("PlayerGui")
	if not gui then
		return
	end
	local h = Instance.new("Highlight")
	h.Adornee = m
	h.DepthMode = Enum.HighlightDepthMode.Occluded
	h.FillTransparency = 0.75
	h.OutlineColor = Color3.fromRGB(67, 235, 217)
	h.Parent = gui
	game:GetService("Debris"):AddItem(h, cfg.ScanDuration)
end
-- Living enemies of p within radius, in line of sight from origin ([Cinematic] throughWalls: any line).
local function nearby(p: Player, origin: Vector3, radius: number, visit: (Model, BasePart) -> (), throughWalls: boolean?)
	local team = Team.teamOf(p)
	if not team then
		return
	end
	local query = RaycastParams.new()
	local ignore: { Instance } = {}
	if p.Character then
		table.insert(ignore, p.Character)
	end
	for id, owner in owners do
		if owner == p then
			table.insert(ignore, pets[id])
		end
	end
	query.FilterDescendantsInstances = ignore
	local function inspect(m: Model)
		local r = m:FindFirstChild("HumanoidRootPart")
		local h = m:FindFirstChildOfClass("Humanoid")
		if
			not r
			or not r:IsA("BasePart")
			or not h
			or h.Health <= 0
			or h.Sit
			or r.Anchored
			or m:FindFirstChildOfClass("ForceField")
		then
			return
		end
		local d = r.Position - origin
		if d.Magnitude > radius then
			return
		end
		local hit = if throughWalls then nil else workspace:Raycast(origin, d, query)
		if not hit or hit.Instance:IsDescendantOf(m) then
			visit(m, r)
		end
	end
	for _, o in Players:GetPlayers() do
		local char = o.Character
		if char and root(o) and Team.teamOf(o) and Team.teamOf(o) ~= team then
			inspect(char)
		end
	end
	for _, b in Map.bots:GetChildren() do
		if b:IsA("Model") and b:GetAttribute("CrosswireBot") and b:GetAttribute("CrosswireTeam") ~= team then
			inspect(b)
		end
	end
end
-- [Cinematic] Skill visuals for every client (CompanionSkillFx); "Shake" goes only to the players who feel it.
local function fxAll(kind: string, ...: any)
	Net.event("CompanionSkillFx"):FireAllClients(kind, ...)
end
local function fxTo(player: Player, kind: string, ...: any)
	Net.event("CompanionSkillFx"):FireClient(player, kind, ...)
end
----------------------------------------------------------------------------------------------------
-- [Cinematic] Companion skills BEGIN. Server-authoritative; every number is Config.CompanionSkills (SK).
-- tools/blackline/wildlife-smoke.luau loads this block on its own with stand-ins for SK, cfg, Damage,
-- Gate, BuildingCut, Players, Team, Arena, workspace, RaycastParams, nearby, owners, pets, caught,
-- ride, fxAll and fxTo, so the block uses no other local of this file. Times are the skill clock `t`
-- (seconds since the companions spawned), like every other cooldown here.
--
-- Cairn (cairnLunge, from charge() when its bite lands): the same lunge bites a second enemy within
--   DoubleBiteRadius (DoubleBiteShare of the bite, source "Cairn", counts), and, off HornTossCooldown,
--   horn-tosses a third enemy within HornTossRange that was not bitten: HornTossDamage through
--   Damage.hazardDamage ("HornToss": nobody is credited, team deathmatch never scores it), then the
--   root is anchored and flown HornTossHeight up and back down over HornTossSeconds.
-- Aerie (aerieStep, from update() while it flies for its owner; never while ridden, resting, lifting
--   or too close to the end of the flight), first match wins:
--   VOLCANO DROP  a held (tossed or ring-trapped) enemy within GrabRange: dive (GrabSeconds), carry to
--                 the hottest lava part in the arena (BaseParts with a LavaDps attribute, within
--                 LavaSearchRadius) or DropHeight straight up, then the talons open and the body falls
--                 (scripted, anchored) into the lava or back to where it stood; LavaDropDamage /
--                 DropDamage on landing ("VolcanoDrop", non-counting). VolcanoCooldown.
--   GROUND SLAM   an enemy within SlamSearchRange (flat): dive (SlamDiveSeconds) to the floor under it;
--                 SlamDamage ("AerieSlam", counts) to every enemy within SlamRadius in line of sight,
--                 BuildingCut.cutInSphere (SlamMaxCuts; restored on every world reset) and pushLoose;
--                 camera shake for the players inside (Public sessions: only the owner and their team,
--                 as the creator domain does). SlamCooldown.
--   RING TRAP     the nearest enemy within RingRange in line of sight: the rings fly (RingTravelSeconds);
--                 at the clamp the target must still be a valid enemy within RingBreakRange: RingDamage
--                 ("RingTrap", counts), then the root is anchored for RingHoldSeconds (let go early when
--                 the eagle is farther than RingBreakRange). RingCooldown, also on a miss.
--   SKY LIGHTNING (checked after the volcano drop, before the slam) up to SkyMaxTargets nearest enemies
--                 within SkyRange in line of sight: the eagle plays Aerie_RingLaunch (SkillClip), its leg
--                 rings leave at "detach" and clamp at "clamp" (SkyClampSeconds); each target that is still
--                 a valid enemy within SkyBreakRange is tagged non-counting and held (root anchored) under
--                 a blue glow column for SkyTelegraphSeconds, then a bolt from SkyBoltHeight strikes it:
--                 SkyDamage through Damage.hazardDamage ("SkyLightning": nobody is credited, team
--                 deathmatch never scores it). SkyCooldown, also on a miss.
-- Wolves (wolfStep, from update() while a Frostfang or Anubis heels for its owner): one skill at a time,
--   the first one off cooldown with a target wins; the hit lands on the clip marker (SkillClip + ActionAt
--   tell the clients which baked clip to play). Every hit counts (Damage.damage, source = the skill).
--   Frostfang  MOON HOWL (Howl@howl_start) reveals enemies within MoonHowlRadius (line of sight) to the
--              owner's team (SpottedUntil / SpottedTeam) and hastes teammates near the owner (Status
--              "Hasted"); SHADOW POUNCE (Ability@release) leaps on an enemy within PounceRange, bites and
--              pins it (root anchored, PouncePinSeconds); FROST FANG (Bite@contact) bites and slows
--              (Status "Slowed", FrostFangSlow).
--   Anubis     PULSE SCAN (Howl@howl_start) reveals every enemy within PulseScanRadius through walls;
--              EMP BITE (Bite@contact) bites and sets EmpStart / EmpUntil (gadgets, melee powers and
--              companion skills offline: jammed()); JUDGMENT BEAM (Ability@release) hits every enemy in
--              a JudgmentLength x JudgmentWidth line from the chest.
-- An EMP'd owner (jammed) starts no new Aerie or wolf skill.
-- Non-counting: before any HornToss / VolcanoDrop / SkyLightning damage the body gets Gate.markNonCounting for the
-- rest of the skill plus NonCountingTagSeconds, so the lava or the fall that follows never counts either.
-- A cancelled skill (owner lost, eagle down, match over) puts the victim back where the hold began,
-- unanchors it and clears the tag while it lives. A hold ends when its body dies, leaves, gets a
-- ForceField or is unanchored by another system. A respawn is a new body: no hold, no tag.
local SKILL_BITE = "Cairn"
local SKILL_TOSS = "HornToss"
local SKILL_RING = "RingTrap"
local SKILL_SLAM = "AerieSlam"
local SKILL_DROP = "VolcanoDrop"
local SKILL_SKY = "SkyLightning"
local UP = Vector3.yAxis
local EPSILON = 1e-3 -- division guard for zero-length phases
type Hold = {
	kind: string, -- "Toss" | "Ring" | "Grab" | "Carry" | "Fall" | "Sky" | "Pin"
	by: string?, -- Pin: the wolf that holds it
	model: Model,
	root: BasePart,
	humanoid: Humanoid,
	owner: Player,
	team: string?,
	home: CFrame, -- root CFrame where the first hold began; a cancel puts it back here
	lift: number, -- root height above the floor at home
	start: number,
	ends: number,
	from: CFrame,
	to: Vector3, -- Fall: the landing root position
	lava: boolean,
}
type EagleAct = {
	kind: string, -- "Dive" | "Grab" | "Carry" | "Return"
	start: number,
	ends: number,
	from: CFrame,
	to: Vector3, -- Dive: the slam centre on the floor; Grab / Carry: where the eagle goes
	hold: Hold?,
	drop: Vector3, -- Grab: where the talons open
	carry: number, -- Grab: seconds of the carry that follows
	fall: number, -- Grab / Carry: seconds of the fall that follows
}
type RingShot = { model: Model, root: BasePart, owner: Player, clampAt: number }
type SkyShot = { owner: Player, clampAt: number, targets: { { model: Model, root: BasePart } } }
local holds: { [Model]: Hold } = {}
local eagleAct: EagleAct? = nil
local ringShot: RingShot? = nil
local ringHold: Hold? = nil
local skyShot: SkyShot? = nil
local eagleAt: Vector3? = nil -- the eagle's position last step (ring break range)
local ready = { toss = 0, ring = 0, slam = 0, drop = 0, sky = 0 } -- skill clock when each is off cooldown
local aerieBusy = false -- read by eagle(): no lift while an Aerie skill runs
local lavaRoot: Instance? = nil
local lavaList: { BasePart } = {}
-- The living body of a model (root and humanoid), else nil.
local function bodyOf(m: Model): (BasePart?, Humanoid?)
	if m.Parent == nil then
		return nil, nil
	end
	local r = m:FindFirstChild("HumanoidRootPart")
	local h = m:FindFirstChildOfClass("Humanoid")
	if r and r:IsA("BasePart") and h and h.Health > 0 then
		return r, h
	end
	return nil, nil
end
local function teamOfModel(m: Model): string?
	local player = Players:GetPlayerFromCharacter(m)
	if player then
		return Team.teamOf(player)
	end
	local team = m:GetAttribute("CrosswireTeam")
	return if type(team) == "string" then team else nil
end
local function isEnemy(p: Player, m: Model): boolean
	local mine = Team.teamOf(p)
	local theirs = teamOfModel(m)
	return mine ~= nil and theirs ~= nil and mine ~= theirs
end
local function floorUnder(at: Vector3, m: Model): Vector3?
	local ignore: { Instance } = { m }
	for _, pet in pets do
		table.insert(ignore, pet)
	end
	local query = RaycastParams.new()
	query.FilterDescendantsInstances = ignore
	local hit = workspace:Raycast(at, Vector3.new(0, -SK.FloorProbe, 0), query)
	return if hit then hit.Position else nil
end
-- Lets a held body go: moved to `at` when given, unanchored.
local function letGo(entry: Hold, at: CFrame?)
	if holds[entry.model] == entry then
		holds[entry.model] = nil
	end
	if ringHold == entry then
		ringHold = nil
	end
	local r = entry.root
	if r.Parent ~= nil then
		if at then
			r.CFrame = at
		end
		r.Anchored = false
	end
end
-- A skill that did not finish: back where the hold began, unanchored, the tag cleared while it lives.
local function cancelHold(entry: Hold)
	letGo(entry, entry.home)
	if entry.humanoid.Health > 0 then
		Gate.clearNonCounting(entry.model)
	end
	fxAll("Release", entry.model)
end
-- False (and the hold is gone) when the body died, was downed, left, got a ForceField or was let go
-- elsewhere.
local function checkHold(entry: Hold): boolean
	local r, h = bodyOf(entry.model)
	local downed = entry.model:GetAttribute("Downed") == true
	if
		r ~= nil
		and r == entry.root
		and h ~= nil
		and r.Anchored
		and not downed
		and entry.model:FindFirstChildOfClass("ForceField") == nil
	then
		return true
	end
	if downed then
		-- Downed mid-hold by something else: let go where it is and leave the tag alone. A real kill has
		-- already cleared it (StatsSystem), and nothing here may tag the body again (no land(), no drop
		-- damage), so the death that follows counts as that kill's death.
		letGo(entry, nil)
		fxAll("Release", entry.model)
		return false
	end
	local alive = h ~= nil
	letGo(entry, nil) -- a dead body falls from where it is; its tag stays for that death
	if alive then
		Gate.clearNonCounting(entry.model)
	end
	fxAll("Release", entry.model)
	return false
end
local function newHold(kind: string, owner: Player, m: Model, r: BasePart, h: Humanoid, t: number, seconds: number): Hold
	local floor = floorUnder(r.Position, m)
	local entry: Hold = {
		kind = kind,
		by = nil,
		model = m,
		root = r,
		humanoid = h,
		owner = owner,
		team = teamOfModel(m),
		home = r.CFrame,
		lift = if floor then math.clamp(r.Position.Y - floor.Y, SK.RootLiftMin, SK.RootLiftMax) else SK.RootLift,
		start = t,
		ends = t + seconds,
		from = r.CFrame,
		to = r.Position,
		lava = false,
	}
	holds[m] = entry
	r.Anchored = true
	return entry
end
local function land(entry: Hold)
	letGo(entry, CFrame.new(entry.to) * entry.home.Rotation)
	Gate.markNonCounting(entry.model, SKILL_DROP, SK.NonCountingTagSeconds)
	Damage.hazardDamage(entry.model, if entry.lava then SK.LavaDropDamage else SK.DropDamage, SKILL_DROP, entry.to)
	fxAll("Drop", entry.to - UP * entry.lift, entry.lava)
end
-- Toss arcs, ring holds and falls; grabs and carries follow the eagle (stepEagle).
local function stepHolds(t: number)
	for _, entry in table.clone(holds) do
		if holds[entry.model] ~= entry or not checkHold(entry) then
			continue
		end
		local u = math.clamp((t - entry.start) / math.max(entry.ends - entry.start, EPSILON), 0, 1)
		if entry.kind == "Toss" then
			if u >= 1 then
				letGo(entry, entry.home)
			else
				entry.root.CFrame = entry.home + UP * (math.sin(u * math.pi) * SK.HornTossHeight)
			end
		elseif entry.kind == "Ring" then
			local at = eagleAt
			if u >= 1 then
				letGo(entry, entry.home)
			elseif at == nil or (at - entry.root.Position).Magnitude > SK.RingBreakRange then
				cancelHold(entry)
			end
		elseif entry.kind == "Fall" then
			if u >= 1 then
				land(entry)
			else
				entry.root.CFrame = CFrame.new(entry.from.Position:Lerp(entry.to, u * u)) * entry.home.Rotation
			end
		elseif entry.kind == "Sky" then
			if u >= 1 then
				-- the bolt: the tag is renewed first, so the kill it makes never counts
				local at = entry.root.Position
				letGo(entry, nil)
				Gate.markNonCounting(entry.model, SKILL_SKY, SK.NonCountingTagSeconds)
				Damage.hazardDamage(entry.model, SK.SkyDamage, SKILL_SKY, at)
				fxAll("Bolt", at, SK.SkyBoltHeight)
			end
		elseif entry.kind == "Pin" then
			if u >= 1 then
				letGo(entry, nil)
				fxAll("Release", entry.model)
			end
		end
	end
end
local function hornToss(p: Player, from: Vector3, m: Model, r: BasePart, h: Humanoid, t: number): boolean
	local tagged = Gate.nonCountingTag(m) ~= nil
	Gate.markNonCounting(m, SKILL_TOSS, SK.HornTossSeconds + SK.NonCountingTagSeconds)
	if not Damage.hazardDamage(m, SK.HornTossDamage, SKILL_TOSS, from) then
		if not tagged then
			Gate.clearNonCounting(m) -- nothing happened
		end
		return false
	end
	ready.toss = t + SK.HornTossCooldown
	if h.Health <= 0 or r.Parent == nil or r.Anchored or m:GetAttribute("Downed") == true then
		return true -- the toss finished or downed them: no flight; the tag covers that death
	end
	newHold("Toss", p, m, r, h, t, SK.HornTossSeconds)
	fxAll("Toss", m, SK.HornTossHeight, SK.HornTossSeconds)
	return true
end
-- Cairn's lunge after its bite on `first` landed (`amount` = that bite): second bite, then the horn toss.
local function cairnLunge(p: Player, at: Vector3, first: Model, amount: number, t: number)
	local bitten: { [Model]: boolean } = { [first] = true }
	local second: Model? = nil
	local best = SK.DoubleBiteRadius
	nearby(p, at, SK.DoubleBiteRadius, function(m, b)
		local d = (b.Position - at).Magnitude
		if not bitten[m] and not holds[m] and d <= best then
			second, best = m, d
		end
	end)
	local bite = second
	if bite then
		bitten[bite] = true
		Damage.damage(p, bite, amount * SK.DoubleBiteShare, SKILL_BITE, at)
	end
	if t < ready.toss then
		return
	end
	local third: Model? = nil
	local thirdRoot: BasePart? = nil
	best = SK.HornTossRange
	nearby(p, at, SK.HornTossRange, function(m, b)
		local d = (b.Position - at).Magnitude
		if not bitten[m] and not holds[m] and m:GetAttribute("Downed") ~= true and d <= best then
			third, thirdRoot, best = m, b, d
		end
	end)
	local m, r = third, thirdRoot
	local h = if m then m:FindFirstChildOfClass("Humanoid") else nil
	if m and r and h then
		hornToss(p, at, m, r, h, t)
	end
end
local function startRing(p: Player, eagleModel: Model, at: Vector3, t: number): boolean
	local pick: Model? = nil
	local pickRoot: BasePart? = nil
	local best = SK.RingRange
	nearby(p, at, SK.RingRange, function(m, b)
		local d = (b.Position - at).Magnitude
		if not holds[m] and m:GetAttribute("Downed") ~= true and d <= best then
			pick, pickRoot, best = m, b, d
		end
	end)
	local m, r = pick, pickRoot
	if not m or not r then
		return false
	end
	ready.ring = t + SK.RingCooldown
	ringShot = { model = m, root = r, owner = p, clampAt = t + SK.RingTravelSeconds }
	fxAll("Rings", eagleModel, m, SK.RingTravelSeconds, SK.RingHoldSeconds)
	return true
end
local function clampRing(p: Player, shot: RingShot, at: Vector3, t: number)
	ringShot = nil
	local m = shot.model
	local r, h = bodyOf(m)
	if
		not r
		or not h
		or r ~= shot.root
		or r.Anchored
		or shot.owner ~= p
		or holds[m]
		or m:FindFirstChildOfClass("ForceField")
		or m:GetAttribute("Downed") == true
		or (r.Position - at).Magnitude > SK.RingBreakRange
		or not isEnemy(p, m)
	then
		fxAll("Release", m) -- the rings miss
		return
	end
	if not Damage.damage(p, m, SK.RingDamage, SKILL_RING, at) or h.Health <= 0 or r.Anchored or m:GetAttribute("Downed") == true then
		fxAll("Release", m)
		return
	end
	ringHold = newHold("Ring", p, m, r, h, t, SK.RingHoldSeconds)
end
-- Sky lightning: the rings leave for up to SkyMaxTargets enemies (nearest first); false when none.
local function startSky(p: Player, eagleModel: Model, at: Vector3, t: number): boolean
	local picks: { { model: Model, root: BasePart, d: number } } = {}
	nearby(p, at, SK.SkyRange, function(m, b)
		if not holds[m] and m:GetAttribute("Downed") ~= true then
			table.insert(picks, { model = m, root = b, d = (b.Position - at).Magnitude })
		end
	end)
	if #picks == 0 then
		return false
	end
	table.sort(picks, function(x, y)
		return x.d < y.d
	end)
	local targets: { { model: Model, root: BasePart } } = {}
	for i = 1, math.min(#picks, SK.SkyMaxTargets) do
		table.insert(targets, { model = picks[i].model, root = picks[i].root })
	end
	ready.sky = t + SK.SkyCooldown
	skyShot = { owner = p, clampAt = t + SK.SkyClampSeconds, targets = targets }
	eagleModel:SetAttribute("SkillClip", "Aerie_RingLaunch")
	eagleModel:SetAttribute("ActionAt", t)
	for _, target in targets do
		fxAll("Sky", eagleModel, target.model, SK.SkyClampSeconds, SK.SkyTelegraphSeconds)
	end
	return true
end
-- At "clamp": every target still valid is tagged non-counting and held under the telegraph column.
local function clampSky(p: Player, shot: SkyShot, at: Vector3, t: number)
	skyShot = nil
	for _, target in shot.targets do
		local m = target.model
		local r, h = bodyOf(m)
		if
			not r
			or not h
			or r ~= target.root
			or r.Anchored
			or shot.owner ~= p
			or holds[m]
			or m:FindFirstChildOfClass("ForceField")
			or m:GetAttribute("Downed") == true
			or (r.Position - at).Magnitude > SK.SkyBreakRange
			or not isEnemy(p, m)
		then
			fxAll("Release", m) -- these rings miss
		else
			Gate.markNonCounting(m, SKILL_SKY, SK.SkyTelegraphSeconds + SK.NonCountingTagSeconds)
			newHold("Sky", p, m, r, h, t, SK.SkyTelegraphSeconds)
		end
	end
end
local function skyHeld(): boolean
	for _, entry in holds do
		if entry.kind == "Sky" then
			return true
		end
	end
	return false
end
-- Server time for the replicated EMP and reveal attributes.
local function serverNow(): number
	return workspace:GetServerTimeNow()
end
-- True while p's character is EMP'd (Anubis's EMP Bite or the EMP gadget): no new companion skill.
local function jammed(p: Player): boolean
	local c = p.Character
	local untilAt = if c then c:GetAttribute("EmpUntil") else nil
	return type(untilAt) == "number" and untilAt > serverNow()
end
local function startSlam(p: Player, cf: CFrame, t: number): boolean
	local at = cf.Position
	local pick: Model? = nil
	local pickRoot: BasePart? = nil
	local best = SK.SlamSearchRange
	nearby(p, at, SK.SlamSearchRange + cfg.Height, function(m, b)
		local flat = Vector3.new(b.Position.X - at.X, 0, b.Position.Z - at.Z).Magnitude
		if not holds[m] and flat <= best then
			pick, pickRoot, best = m, b, flat
		end
	end)
	local m, r = pick, pickRoot
	if not m or not r then
		return false
	end
	local centre = floorUnder(r.Position, m) or (r.Position - UP * SK.RootLift)
	ready.slam = t + SK.SlamCooldown
	eagleAct = { kind = "Dive", start = t, ends = t + SK.SlamDiveSeconds, from = cf, to = centre, hold = nil, drop = centre, carry = 0, fall = 0 }
	return true
end
local function slamImpact(p: Player, centre: Vector3)
	fxAll("Slam", centre, SK.SlamRadius)
	nearby(p, centre + UP * SK.RootLift, SK.SlamRadius, function(m)
		if not holds[m] then
			Damage.damage(p, m, SK.SlamDamage, SKILL_SLAM, centre)
		end
	end)
	local ok, err = pcall(function()
		BuildingCut.cutInSphere(p, centre, SK.SlamRadius, SK.SlamMaxCuts)
		BuildingCut.pushLoose(centre, SK.SlamRadius, SK.SlamDebrisPush)
	end)
	if not ok then
		warn("[Cinematic] slam building cut failed: " .. tostring(err))
	end
	local public = Gate.sessionKind() == "Public"
	local team = Team.teamOf(p)
	for _, other in Players:GetPlayers() do
		if public and other ~= p and (team == nil or Team.teamOf(other) ~= team) then
			continue -- Public: only the owner and their team feel it (as the creator domain does)
		end
		local c = other.Character
		local r = c and c:FindFirstChild("HumanoidRootPart")
		if r and r:IsA("BasePart") and (r.Position - centre).Magnitude <= SK.SlamRadius then
			fxTo(other, "Shake", SK.SlamShake, SK.SlamShakeSeconds)
		end
	end
end
local function lavaParts(): { BasePart }
	local arena = Arena.active()
	local rootModel: Instance? = if arena then arena.model else nil
	if rootModel ~= lavaRoot then
		lavaRoot = rootModel
		lavaList = {}
		if rootModel then
			for _, d in rootModel:GetDescendants() do
				if d:IsA("BasePart") and type(d:GetAttribute("LavaDps")) == "number" then
					table.insert(lavaList, d)
				end
			end
		end
	end
	return lavaList
end
-- The top centre of the hottest lava part within LavaSearchRadius (flat) of `from`; the nearest wins a tie.
local function lavaTarget(from: Vector3): Vector3?
	local best: Vector3? = nil
	local bestDps, bestDistance = -math.huge, math.huge
	for _, part in lavaParts() do
		local dps = part:GetAttribute("LavaDps")
		if part.Parent == nil or type(dps) ~= "number" then
			continue
		end
		local pcf, size = part.CFrame, part.Size
		local half = (math.abs(pcf.RightVector.Y) * size.X + math.abs(pcf.UpVector.Y) * size.Y + math.abs(pcf.LookVector.Y) * size.Z) / 2
		local top = pcf.Position + UP * half
		local distance = Vector3.new(top.X - from.X, 0, top.Z - from.Z).Magnitude
		if distance <= SK.LavaSearchRadius and (dps > bestDps or (dps == bestDps and distance < bestDistance)) then
			best, bestDps, bestDistance = top, dps, distance
		end
	end
	return best
end
local function startGrab(p: Player, eagleModel: Model, cf: CFrame, t: number, left: number): boolean
	local at = cf.Position
	local pick: Hold? = nil
	local best = SK.GrabRange
	for m, entry in holds do
		if
			(entry.kind == "Toss" or entry.kind == "Ring")
			and entry.humanoid.Health > 0
			and entry.root.Parent ~= nil
			and m:GetAttribute("Downed") ~= true
			and isEnemy(p, m)
		then
			local d = (entry.root.Position - at).Magnitude
			if d <= best then
				pick, best = entry, d
			end
		end
	end
	local entry = pick
	if not entry then
		return false
	end
	local grabAt = entry.root.Position
	local lava = lavaTarget(grabAt)
	local dropAt = if lava then lava + UP * SK.LavaDropHeight else entry.home.Position + UP * SK.DropHeight
	local landing = if lava then lava + UP * entry.lift else entry.home.Position
	local carry = math.clamp((dropAt - grabAt).Magnitude / SK.CarrySpeed, SK.CarryMinSeconds, SK.CarryMaxSeconds)
	local height = math.max(dropAt.Y - SK.TalonOffset - landing.Y, 0)
	local fall = math.clamp(math.sqrt(2 * height / math.max(workspace.Gravity, EPSILON)), EPSILON, SK.FallMaxSeconds)
	if left < SK.GrabSeconds + carry + fall then
		return false -- the flight ends first
	end
	ready.drop = t + SK.VolcanoCooldown
	if ringHold == entry then
		ringHold = nil
		fxAll("Release", entry.model) -- the talons take over from the rings
	end
	entry.kind = "Grab"
	entry.owner = p
	entry.start = t
	entry.ends = t + SK.GrabSeconds
	entry.from = entry.root.CFrame
	entry.to = landing
	entry.lava = lava ~= nil
	Gate.markNonCounting(entry.model, SKILL_DROP, SK.GrabSeconds + carry + fall + SK.NonCountingTagSeconds)
	eagleAct = {
		kind = "Grab",
		start = t,
		ends = t + SK.GrabSeconds,
		from = cf,
		to = grabAt + UP * SK.TalonOffset,
		hold = entry,
		drop = dropAt,
		carry = carry,
		fall = fall,
	}
	fxAll("Carry", eagleModel, entry.model, SK.GrabSeconds + carry)
	return true
end
-- The eagle faces where it goes (level); straight up or down keeps its old heading.
local function face(from: Vector3, to: Vector3, fallback: CFrame): CFrame
	local d = to - from
	local flat = Vector3.new(d.X, 0, d.Z)
	if flat.Magnitude < EPSILON then
		return CFrame.new(from) * fallback.Rotation
	end
	return CFrame.lookAt(from, from + flat)
end
local function returning(at: Vector3, rotation: CFrame, t: number): EagleAct
	return { kind = "Return", start = t, ends = t + SK.ReturnSeconds, from = CFrame.new(at) * rotation.Rotation, to = at, hold = nil, drop = at, carry = 0, fall = 0 }
end
local function stepEagle(p: Player, cf: CFrame, act: EagleAct, t: number): CFrame
	local u = math.clamp((t - act.start) / math.max(act.ends - act.start, EPSILON), 0, 1)
	if act.kind == "Dive" then
		local pos = act.from.Position:Lerp(act.to + UP * SK.TalonOffset, u * u)
		if u >= 1 then
			eagleAct = returning(pos, act.from, t)
			slamImpact(p, act.to)
		end
		return face(pos, act.to, act.from)
	elseif act.kind == "Grab" or act.kind == "Carry" then
		local entry = act.hold
		if entry == nil or holds[entry.model] ~= entry or not checkHold(entry) then
			local from = eagleAt or cf.Position
			eagleAct = returning(from, cf, t) -- the victim is gone: back to the flight path
			return CFrame.new(from) * cf.Rotation
		end
		if act.kind == "Grab" then
			local pos = act.from.Position:Lerp(act.to, u)
			if u >= 1 then
				entry.kind = "Carry"
				entry.start = t
				entry.ends = t + act.carry
				eagleAct = {
					kind = "Carry",
					start = t,
					ends = t + act.carry,
					from = CFrame.new(act.to) * act.from.Rotation,
					to = act.drop,
					hold = entry,
					drop = act.drop,
					carry = act.carry,
					fall = act.fall,
				}
			end
			return face(pos, act.to, act.from)
		end
		local pos = act.from.Position:Lerp(act.to, u * u * (3 - 2 * u))
		entry.root.CFrame = CFrame.new(pos - UP * SK.TalonOffset) * entry.home.Rotation
		if u >= 1 then
			-- the talons open: the body falls (stepHolds) and the eagle goes back to its flight path
			entry.kind = "Fall"
			entry.start = t
			entry.ends = t + act.fall
			entry.from = entry.root.CFrame
			eagleAct = returning(pos, act.from, t)
		end
		return face(pos, act.to, act.from)
	end
	local pos = act.from.Position:Lerp(cf.Position, u)
	if u >= 1 then
		eagleAct = nil
		return cf
	end
	return CFrame.new(pos) * cf.Rotation
end
-- The Aerie's skills for this step (owner `p` alive and in the match); returns the eagle's CFrame.
local function aerieStep(p: Player, eagleModel: Model, cf: CFrame, t: number, rest: boolean): CFrame
	local shot = ringShot
	if shot and t >= shot.clampAt then
		clampRing(p, shot, eagleAt or cf.Position, t)
	end
	local sky = skyShot
	if sky and t >= sky.clampAt then
		clampSky(p, sky, eagleAt or cf.Position, t)
	end
	local out = cf
	local act = eagleAct
	if act then
		out = stepEagle(p, cf, act, t)
	elseif not ride and not caught and not rest and not jammed(p) then
		local cycle = cfg.FlightSeconds + cfg.RestSeconds
		local left = cycle - t % cycle
		if t >= ready.drop and ringShot == nil and skyShot == nil and not skyHeld() and startGrab(p, eagleModel, cf, t, left - SK.ReturnSeconds) then
			out = cf
		elseif ringShot == nil and ringHold == nil and skyShot == nil and not skyHeld() then
			if
				t >= ready.sky
				and left > SK.SkyClampSeconds + SK.SkyTelegraphSeconds
				and startSky(p, eagleModel, cf.Position, t)
			then
				out = cf
			elseif t >= ready.slam and left > SK.SlamDiveSeconds + SK.ReturnSeconds and startSlam(p, cf, t) then
				out = cf
			elseif t >= ready.ring and left > SK.RingTravelSeconds + SK.RingHoldSeconds then
				startRing(p, eagleModel, cf.Position, t)
			end
		end
	end
	eagleAt = out.Position
	aerieBusy = eagleAct ~= nil or ringShot ~= nil or ringHold ~= nil or skyShot ~= nil or skyHeld()
	return out
end
-- The Aerie lost its owner, its life or its flight: rings and talons let go.
local function cancelAerie()
	local shot = ringShot
	ringShot = nil
	if shot then
		fxAll("Release", shot.model)
	end
	local held = ringHold
	if held then
		cancelHold(held)
	end
	local sky = skyShot
	skyShot = nil
	if sky then
		for _, target in sky.targets do
			fxAll("Release", target.model)
		end
	end
	if next(holds) ~= nil then -- (called every step while the Aerie has no owner: no clone when idle)
		for _, entry in table.clone(holds) do
			if entry.kind == "Sky" and holds[entry.model] == entry then
				cancelHold(entry) -- no bolt: back where it stood, the tag cleared
			end
		end
	end
	local act = eagleAct
	eagleAct = nil
	local entry = if act then act.hold else nil
	if entry and holds[entry.model] == entry and (entry.kind == "Grab" or entry.kind == "Carry") then
		cancelHold(entry)
	end
	aerieBusy = false
end
-- Wolves --------------------------------------------------------------------------------------------
type WolfAct = {
	skill: string,
	wolf: string, -- the wolf id (a pin remembers it)
	start: number,
	hitAt: number,
	ends: number,
	hit: boolean,
	target: Model?,
	root: BasePart?,
	from: Vector3,
	dir: Vector3, -- flat facing
}
type Wolf = { owner: Player?, at: Vector3?, act: WolfAct?, ready: { [string]: number } }
local wolves: { [string]: Wolf } = {}
-- Per wolf, in the order they are tried.
local WOLF_SKILLS: { [string]: { string } } = {
	Frostfang = { "MoonHowl", "ShadowPounce", "FrostFang" },
	Anubis = { "PulseScan", "EMPBite", "JudgmentBeam" },
}
local SKILL_CLIPS: { [string]: string } = {
	MoonHowl = "Howl",
	PulseScan = "Howl",
	FrostFang = "Bite",
	EMPBite = "Bite",
	ShadowPounce = "Ability",
	JudgmentBeam = "Ability",
}
local function wolfCooldown(skill: string): number
	return if skill == "MoonHowl"
		then SK.MoonHowlCooldown
		elseif skill == "ShadowPounce" then SK.PounceCooldown
		elseif skill == "FrostFang" then SK.FrostFangCooldown
		elseif skill == "PulseScan" then SK.PulseScanCooldown
		elseif skill == "EMPBite" then SK.EmpBiteCooldown
		else SK.JudgmentCooldown
end
-- How far the skill reaches for its target (howls: their radius).
local function wolfRange(skill: string): number
	return if skill == "MoonHowl"
		then SK.MoonHowlRadius
		elseif skill == "ShadowPounce" then SK.PounceRange
		elseif skill == "FrostFang" then SK.FrostFangRange
		elseif skill == "PulseScan" then SK.PulseScanRadius
		elseif skill == "EMPBite" then SK.EmpBiteRange
		else SK.JudgmentLength
end
local function wolfHitSeconds(skill: string): number
	local clip = SKILL_CLIPS[skill]
	return if clip == "Howl" then SK.WolfHowlSeconds elseif clip == "Bite" then SK.WolfBiteSeconds else SK.WolfAbilitySeconds
end
local function flatUnit(v: Vector3, fallback: Vector3): Vector3
	local flat = Vector3.new(v.X, 0, v.Z)
	return if flat.Magnitude > EPSILON then flat.Unit else fallback
end
-- The owner's team sees m (outlined through walls) until untilAt; a longer mark is kept.
local function reveal(m: Model, team: string, untilAt: number)
	local current = m:GetAttribute("SpottedUntil")
	if m:GetAttribute("SpottedTeam") == team and type(current) == "number" and current >= untilAt then
		return
	end
	m:SetAttribute("SpottedUntil", untilAt)
	m:SetAttribute("SpottedTeam", team)
end
-- The first blocking hit on the line from `from` to `to` that is not part of m (the target), the owner's
-- character or a companion; nil when the line is clear.
local function blockedAt(p: Player, from: Vector3, to: Vector3, m: Model?): RaycastResult?
	local ignore: { Instance } = {}
	if p.Character then
		table.insert(ignore, p.Character)
	end
	for _, pet in pets do
		table.insert(ignore, pet)
	end
	if m then
		table.insert(ignore, m)
	end
	local query = RaycastParams.new()
	query.FilterDescendantsInstances = ignore
	return workspace:Raycast(from, to - from, query)
end
-- A bite / pounce target at the hit: still the same living, unshielded enemy near the leap, and in line
-- of sight from the wolf's chest at `at` (server validated on the hit frame, not only when it started).
-- (`at` nil: no sight check; the Judgment Beam only re-aims with it and nearby() checks each victim.)
local function stillThere(p: Player, act: WolfAct, range: number, at: Vector3?): (Model?, BasePart?, Humanoid?)
	local m = act.target
	if not m then
		return nil, nil, nil
	end
	local r, h = bodyOf(m)
	if
		not r
		or not h
		or r ~= act.root
		or r.Anchored
		or m:FindFirstChildOfClass("ForceField")
		or m:GetAttribute("Downed") == true
		or (r.Position - act.from).Magnitude > range + SK.WolfBiteReach + 4
		or not isEnemy(p, m)
		or (at ~= nil and blockedAt(p, at + UP * SK.WolfChestHeight, r.Position, m) ~= nil)
	then
		return nil, nil, nil
	end
	return m, r, h
end
-- The skill's effect on its marked frame. `at` = the wolf's position, `bond` = the bond damage scale.
local function wolfHit(p: Player, wolfModel: Model, act: WolfAct, at: Vector3, bond: number, t: number)
	local skill = act.skill
	local team = Team.teamOf(p)
	if skill == "MoonHowl" or skill == "PulseScan" then
		if not team then
			return
		end
		local howl = skill == "MoonHowl"
		local radius = if howl then SK.MoonHowlRadius else SK.PulseScanRadius
		local untilAt = serverNow() + (if howl then SK.MoonHowlRevealSeconds else SK.PulseScanSeconds)
		nearby(p, at, radius, function(m)
			reveal(m, team, untilAt)
		end, not howl)
		fxAll(if howl then "Howl" else "Scan", wolfModel, radius)
		if howl then
			local c = p.Character
			local mine = if c then c:FindFirstChild("HumanoidRootPart") else nil
			if mine and mine:IsA("BasePart") then
				for _, o in Players:GetPlayers() do
					local oc = o.Character
					local orr = if oc then oc:FindFirstChild("HumanoidRootPart") else nil
					if
						oc
						and orr
						and orr:IsA("BasePart")
						and Team.teamOf(o) == team
						and (orr.Position - mine.Position).Magnitude <= SK.MoonHowlAllyRadius
					then
						Status.apply(oc, "Hasted", SK.MoonHowlHasteSeconds, SK.MoonHowlHaste)
					end
				end
			end
		end
	elseif skill == "JudgmentBeam" then
		local origin = at + UP * SK.WolfChestHeight
		local dir = act.dir
		local m, r = stillThere(p, act, SK.JudgmentLength)
		if m and r and (r.Position - origin).Magnitude > EPSILON then
			dir = (r.Position - origin).Unit -- re-aimed at the release frame
		end
		local half = SK.JudgmentWidth / 2 + SK.JudgmentBodyRadius
		nearby(p, origin, SK.JudgmentLength + half, function(victim, b)
			local rel = b.Position - origin
			local along = rel:Dot(dir)
			if along >= 0 and along <= SK.JudgmentLength + half and (rel - dir * along).Magnitude <= half then
				Damage.damage(p, victim, SK.JudgmentDamage * bond, skill, origin)
			end
		end)
		fxAll("Beam", origin, origin + dir * SK.JudgmentLength)
	else
		local m, r, h = stillThere(p, act, wolfRange(skill), at)
		if not m or not r or not h then
			-- a miss (gone, shielded, out of reach or behind a wall). No "Release": the wolf put no visual
			-- on its target, and a Release would end another companion's hold visuals on that body.
			return
		end
		local amount = if skill == "ShadowPounce"
			then SK.PounceDamage
			elseif skill == "FrostFang" then SK.FrostFangDamage
			else SK.EmpBiteDamage
		if not Damage.damage(p, m, amount * bond, skill, at) or h.Health <= 0 or m:GetAttribute("Downed") == true then
			return
		end
		if skill == "ShadowPounce" then
			if not r.Anchored and not holds[m] then
				local entry = newHold("Pin", p, m, r, h, t, SK.PouncePinSeconds)
				entry.by = act.wolf
				fxAll("Pin", m, SK.PouncePinSeconds)
			end
		elseif skill == "FrostFang" then
			Status.apply(m, "Slowed", SK.FrostFangSlowSeconds, SK.FrostFangSlow)
			fxAll("Frost", m, SK.FrostFangSlowSeconds)
		else
			local now = serverNow()
			local previous = m:GetAttribute("EmpUntil")
			m:SetAttribute("EmpStart", now)
			m:SetAttribute("EmpUntil", math.max(now + SK.EmpBiteSeconds, if type(previous) == "number" then previous else 0))
			fxAll("Emp", m, SK.EmpBiteSeconds)
		end
	end
end
-- Starts the first ready skill that has a target; false when none.
local function wolfStart(p: Player, id: string, wolfModel: Model, w: Wolf, at: Vector3, facing: Vector3, t: number): boolean
	for _, skill in WOLF_SKILLS[id] or {} do
		if t < (w.ready[skill] or 0) then
			continue
		end
		local range = wolfRange(skill)
		local pick: Model? = nil
		local pickRoot: BasePart? = nil
		local best = range
		nearby(p, at, range, function(m, b)
			local d = (b.Position - at).Magnitude
			if not holds[m] and m:GetAttribute("Downed") ~= true and d <= best then
				pick, pickRoot, best = m, b, d
			end
		end, skill == "PulseScan")
		local m, r = pick, pickRoot
		if not m or not r then
			continue
		end
		local hit = wolfHitSeconds(skill)
		w.ready[skill] = t + wolfCooldown(skill)
		w.act = {
			skill = skill,
			wolf = id,
			start = t,
			hitAt = t + hit,
			ends = t + hit + SK.WolfRecoverSeconds,
			hit = false,
			target = m,
			root = r,
			from = at,
			dir = flatUnit(r.Position - at, facing),
		}
		wolfModel:SetAttribute("SkillClip", SKILL_CLIPS[skill])
		wolfModel:SetAttribute("ActionAt", t)
		return true
	end
	return false
end
-- A tamed wolf for this step (owner `p` alive in the match, `ownerRoot` its root): heels at the owner's
-- side, or runs its skill. `cf` = where it stands now (the patrol pose before it was tamed). Returns the
-- wolf's CFrame.
local function wolfStep(p: Player, id: string, wolfModel: Model, ownerRoot: BasePart, cf: CFrame, t: number, dt: number, bond: number): CFrame
	local w = wolves[id]
	if w == nil or w.owner ~= p then
		w = { owner = p, at = nil, act = nil, ready = {} }
		wolves[id] = w
	end
	local wolf = w :: Wolf
	local at = wolf.at or cf.Position
	if (at - ownerRoot.Position).Magnitude > SK.WolfLeash then
		wolf.act = nil
		at = (ownerRoot.CFrame * CFrame.new(SK.WolfHeelSide, 0, SK.WolfHeelBack)).Position
	end
	local facing = flatUnit(cf.LookVector, flatUnit(ownerRoot.CFrame.LookVector, Vector3.new(0, 0, -1)))
	if wolf.act == nil and not jammed(p) then
		wolfStart(p, id, wolfModel, wolf, at, facing, t)
	end
	local act = wolf.act
	if act then
		local pos = at
		if SKILL_CLIPS[act.skill] ~= "Howl" and act.skill ~= "JudgmentBeam" and not act.hit then
			-- the leap: home on the target, landing WolfBiteReach short of it on the marked frame
			local r = act.root
			local goal = if r and r.Parent then r.Position - act.dir * SK.WolfBiteReach else at
			local u = math.clamp((t - act.start) / math.max(act.hitAt - act.start, EPSILON), 0, 1)
			goal = Vector3.new(goal.X, act.from.Y, goal.Z)
			-- no leaping through geometry: stop WolfBiteReach short of the first wall on the way
			local chest = UP * SK.WolfChestHeight
			local wall = blockedAt(p, act.from + chest, goal + chest, act.target)
			if wall then
				local reach = math.max(Vector3.new(wall.Position.X - act.from.X, 0, wall.Position.Z - act.from.Z).Magnitude - SK.WolfBiteReach, 0)
				goal = act.from + flatUnit(goal - act.from, act.dir) * reach
			end
			pos = act.from:Lerp(goal, u)
		end
		if not act.hit and t >= act.hitAt then
			act.hit = true
			wolfHit(p, wolfModel, act, pos, bond, t)
		end
		if t >= act.ends then
			wolf.act = nil
		end
		wolf.at = pos
		return CFrame.lookAt(pos, pos + act.dir)
	end
	-- heel: beside the owner, on the floor
	local goal = (ownerRoot.CFrame * CFrame.new(SK.WolfHeelSide, 0, SK.WolfHeelBack)).Position
	local floor = floorUnder(goal + UP * SK.RootLift, wolfModel)
	local lift = cf.Position.Y - (floorUnder(cf.Position, wolfModel) or (cf.Position - UP * SK.RootLift)).Y
	goal = Vector3.new(goal.X, if floor then floor.Y + math.clamp(lift, SK.RootLiftMin, SK.RootLiftMax) else at.Y, goal.Z)
	local d = goal - at
	local step = math.min(d.Magnitude, SK.WolfSpeed * dt)
	local pos = if d.Magnitude > EPSILON then at + d.Unit * step else goal
	wolf.at = pos
	local look = if step > EPSILON then flatUnit(d, facing) else flatUnit(ownerRoot.CFrame.LookVector, facing)
	return CFrame.lookAt(pos, pos + look)
end
-- The wolf lost its owner, or its owner is down / seated for now (`interrupted`: it waits where it
-- stood): its pin lets go, its skill stops. The cooldowns stay with the wolf record (w.owner is kept), so
-- dying, sitting or re-taming never recharges a skill; wolfStep starts a fresh record only for a new
-- owner, and resetSkills wipes them all.
local function cancelWolf(id: string, interrupted: boolean?)
	local w = wolves[id]
	if w then
		w.act = nil
		if not interrupted then
			w.at = nil
		end
	end
	if next(holds) == nil then
		return -- (called every step for an untamed wolf: no clone when nothing is held)
	end
	for _, entry in table.clone(holds) do
		if entry.kind == "Pin" and entry.by == id and holds[entry.model] == entry then
			cancelHold(entry)
		end
	end
end
resetSkills = function()
	cancelAerie()
	for id in table.clone(wolves) do
		cancelWolf(id)
	end
	table.clear(wolves)
	for _, entry in table.clone(holds) do
		cancelHold(entry)
	end
	table.clear(holds)
	ready.toss, ready.ring, ready.slam, ready.drop, ready.sky = 0, 0, 0, 0, 0
	eagleAt = nil
	lavaRoot = nil
	lavaList = {}
end
-- [Cinematic] Companion skills END
----------------------------------------------------------------------------------------------------
local function eagle(p: Player, cf: CFrame, t: number): CFrame
	if t >= visionAt then
		visionAt = t + cfg.ScanPeriod / scale(p, "Aerie")
		nearby(p, cf.Position, cfg.Vision, function(m)
			mark(m, p)
		end)
	end
	if ride then
		return cf
	end
	if
		not caught
		and not used
		and not aerieBusy -- [Cinematic] no lift while a ring trap, slam or volcano drop runs
		and (t % (cfg.FlightSeconds + cfg.RestSeconds)) < cfg.FlightSeconds + cfg.RestSeconds - cfg.LiftTime
	then
		nearby(p, cf.Position, cfg.CatchRadius, function(m, b)
			if
				caught or workspace:Raycast(b.Position + Vector3.new(0, 3, 0), Vector3.new(0, cfg.LiftHeight + 3, 0))
			then
				return
			end
			caught = { body = b, model = m, origin = b.CFrame, time = t }
			b.Anchored = true
			used = true
		end)
	end
	local c = caught
	if c then
		local u = math.clamp((t - c.time) / cfg.LiftTime, 0, 1)
		if not c.body.Parent or c.model:FindFirstChildOfClass("ForceField") then
			drop()
		elseif u >= 1 then
			drop()
			Damage.damage(p, c.model, cfg.SlamDamage, "Aerie", cf.Position)
		else
			c.body.CFrame = c.origin + Vector3.new(0, math.sin(u * math.pi) * cfg.LiftHeight, 0)
			return c.body.CFrame * CFrame.new(0, 3, 0)
		end
	end
	return cf
end
local function buoy(p: Player, cf: CFrame, t: number): CFrame
	if not climbStart then
		climbStart = { time = t, pos = cf.Position }
	end
	local start = assert(climbStart)
	local elapsed = t - start.time
	if elapsed > cfg.ClimbTime + cfg.RopeTime then
		retract()
		p:SetAttribute("CompanionStatus", nil)
		owners.Buoy = nil
		pets.Buoy:SetAttribute("Tamer", nil)
		return cf
	end
	local pose, ready = Motion.climb(start.pos, elapsed)
	if ready and not rope then
		local ladder = Instance.new("TrussPart")
		ladder.Name = "BuoyRope"
		ladder.Anchored = true
		ladder.Size = Vector3.new(2, cfg.RopeTop.Y, 2)
		ladder.Position = (cfg.RopeFoot + cfg.RopeTop) * 0.5
		ladder.Color = Color3.fromRGB(225, 158, 68)
		ladder.Parent = workspace
		rope = ladder
		for _, x in { -1, 1 } do
			local cord = Instance.new("Part")
			cord.Anchored = true
			cord.CanCollide = false
			cord.Size = Vector3.new(0.18, ladder.Size.Y, 0.18)
			cord.Position = ladder.Position + Vector3.new(x, 0, 1)
			cord.Material = Enum.Material.Fabric
			cord.Color = ladder.Color
			cord.Parent = ladder
		end
	end
	if t >= nextScan then
		nextScan = t + cfg.ScanPeriod / scale(p, "Buoy")
		nearby(p, pose.Position, cfg.Radius, function(m)
			mark(m, p)
		end)
		for name, other in pets do
			if name ~= "Buoy" and (other:GetPivot().Position - pose.Position).Magnitude < cfg.Radius then
				mark(other, p)
			end
		end
	end
	return pose
end
local function stomp(p: Player, cf: CFrame, t: number)
	if t < stompAt then
		return
	end
	local fired = false
	nearby(p, cf.Position, cfg.StompRadius, function(m, b)
		local delta = b.Position - cf.Position
		if delta.Magnitude > 0.01 and delta.Unit:Dot(cf.LookVector) > 0.45 then
			fired = true
			Damage.damage(p, m, math.floor(cfg.StompDamage * scale(p, "Brineback")), "CrystalStomp", cf.Position)
		end
	end)
	if fired then
		pets.Brineback:SetAttribute("ActionAt", t)
		stompAt = t + cfg.StompCooldown
		for i = -2, 2 do
			local tip = cf.Position + (cf * CFrame.Angles(0, i * 0.44, 0)).LookVector * cfg.StompRadius
			effect(cf.Position, tip, Color3.fromRGB(47, 255, 195), 0.32)
		end
	end
end
local function gaze(p: Player, cf: CFrame, t: number)
	if t < gazeAt or (manual and not command) then
		return
	end
	local best = cfg.GazeRange
	local target: Model? = nil
	local point = cf.Position
	nearby(p, cf.Position, cfg.GazeRange, function(m, b)
		local d = (b.Position - cf.Position).Magnitude
		if d < best then
			target = m
			point = b.Position
			best = d
		end
	end)
	local victim = target
	if victim then
		command = false
		gazeAt = t + cfg.GazeCooldown
		for _, k in { -1, 1 } do
			effect(cf:PointToWorldSpace(Vector3.new(k * 0.5, 1.5, -2.4)), point, Color3.fromRGB(197, 96, 255), 0.14)
		end
		Damage.damage(p, victim, math.floor(cfg.GazeDamage * scale(p, "Cairn")), "VioletGaze", cf.Position)
	end
end
local function hitPet(part: Instance, amount: number, attacker: Player?): boolean
	if not attacker or not live() or not root(attacker) then
		return false
	end
	for id, p in owners do
		local m = pets[id]
		if not m or m.Parent ~= workspace or not part:IsDescendantOf(m) then
			continue
		end
		if not Team.teamOf(attacker) or Team.teamOf(attacker) == Team.teamOf(p) then
			return false
		end
		local entry = record(p.UserId, id)
		if lose(entry, amount, os.clock()) then
			owners[id] = nil
			m:SetAttribute("Tamer", nil)
			m:SetAttribute("Status", nil)
			p:SetAttribute("CompanionStatus", string.format("%s  |  %d lives remaining", id, entry.lives))
			if id == "Aerie" then
				drop()
				release()
				used = false
				cancelAerie() -- [Cinematic] rings and talons let go
			end
			if id == "Buoy" then
				retract()
			end
			if id == "Cairn" then
				wolf = nil
				manual = false
				command = false
			end
			if id == "Frostfang" or id == "Anubis" then
				cancelWolf(id) -- [Cinematic] its pin lets go
			end
			m.Parent = nil
			task.delay(cfg.Respawn, function()
				if pets[id] == m then
					m.Parent = workspace
				end
			end)
			if id == "Brineback" then
				local pos = m:GetPivot().Position
				effect(pos - Vector3.yAxis, pos + Vector3.yAxis, Color3.fromRGB(150, 255, 65), cfg.DeathRadius * 2)
				nearby(p, pos, cfg.DeathRadius, function(victim)
					Damage.damage(p, victim, cfg.DeathDamage, "LastVenom", pos)
				end)
			end
		end
		return true
	end
	return false
end
-- `jam`: the owner is EMP'd, so no gaze, no charge and no bite; Cairn still moves as usual (no snap).
local function charge(p: Player, cf: CFrame, t: number, dt: number, jam: boolean): CFrame
	local pos = wolf or cf.Position
	if not jam then
		gaze(p, CFrame.new(pos) * cf.Rotation, t)
	end
	local best = cfg.ChargeRadius
	local target: Model? = nil
	local goal = cf.Position
	if t >= nextCharge and not jam then
		nearby(p, pos, cfg.ChargeRadius, function(bot, b)
			local delta = b.Position - pos
			if delta.Magnitude < best and math.abs(delta.Y) < 3 then
				best, target, goal = delta.Magnitude, bot, Vector3.new(b.Position.X, pos.Y, b.Position.Z)
			end
		end)
	end
	if target and t >= nextScout then
		mark(target, p)
		nextScout = t + cfg.ScanPeriod
	end
	if target and best <= cfg.BiteRange then
		pets.Cairn:SetAttribute("ActionAt",t)
		nextCharge = t + cfg.Cooldown
		local horn = level(p, "Cairn") >= 2
		local amount = cfg.Bite + (if horn then cfg.HornDamage else 0)
		if horn then
			for _, k in { -1, 1 } do
				effect(pos + Vector3.new(k, 3, 0), goal, Color3.fromRGB(255, 224, 150), 0.3)
			end
		end
		Damage.damage(p, target, amount, "Cairn", pos)
		cairnLunge(p, pos, target, amount, t) -- [Cinematic] second bite and horn toss
	end
	local d = goal - pos
	if d.Magnitude < 0.01 then
		wolf = goal
		return CFrame.new(goal) * cf.Rotation
	end
	local step = d.Unit * math.min(d.Magnitude, cfg.ChargeSpeed * dt)
	wolf = pos + step
	return CFrame.lookAt(pos + step, pos + step + d.Unit)
end
local function update()
	if not live() then
		if next(pets) or next(ledgers) then
			clear()
		end
		return
	end
	if not next(pets) then
		spawnAll()
	end
	local t = os.clock() - began
	local dt = math.min(t - previous, cfg.Step * 2)
	local cycle = cfg.FlightSeconds + cfg.RestSeconds
	if math.floor(t / cycle) > math.floor(previous / cycle) then
		release()
		drop()
		used = false
		if owners.Aerie then
			owners.Aerie:SetAttribute("CompanionStatus", nil)
		end
		owners.Aerie = nil
		pets.Aerie:SetAttribute("Tamer", nil)
	end
	previous = t
	for id, m in pets do
		local cf, angle, rest = Motion.sample(id, t)
		local p = owners[id]
		local r = root(p)
		if
			p
			and (
				p.Parent ~= Players
				or p:GetAttribute("FlowState") ~= "InMatch"
				or (id == "Aerie" and (not r or (ride ~= nil and r ~= ride)))
			)
		then
			if id == "Aerie" then
				release()
				drop()
			end
			if id == "Frostfang" or id == "Anubis" then
				cancelWolf(id) -- [Cinematic]
			end
			if id == "Buoy" then
				retract()
			end
			p:SetAttribute("CompanionStatus", nil)
			owners[id] = nil
			m:SetAttribute("Tamer", nil)
			p = nil
		end
		local body = assert(m.PrimaryPart)
		body.CanQuery = p ~= nil
		local plate = m:FindFirstChild("Plate") :: BillboardGui
		plate.Enabled = p ~= nil
		if p and r then
			tally(p, id, m, dt)
		end
		if id == "Cairn" then
			local mode = body:FindFirstChild("Mode") :: ProximityPrompt
			local fire = body:FindFirstChild("Fire") :: ProximityPrompt
			mode.Enabled = p ~= nil
			mode.ActionText = if manual then "Enable auto gaze" else "Enable manual gaze"
			fire.Enabled = p ~= nil and manual
			if not p then
				manual = false
				command = false
			end
		end
		local prompt = body:FindFirstChild("Bond") :: ProximityPrompt
		prompt.Enabled = not p and (id ~= "Aerie" or rest)
		if id == "Aerie" then
			local skill = assert(m.PrimaryPart):FindFirstChild("SkySlam") :: ProximityPrompt
			skill.Enabled = prompt.Enabled
			if p and r then
				cf = eagle(p, cf, t)
				cf = aerieStep(p, m, cf, t, rest) -- [Cinematic] ring trap, ground slam, volcano drop
			else
				drop()
				cancelAerie() -- [Cinematic]
			end
		end
		if id == "Aerie" and ride then
			ride.CFrame = cf * CFrame.new(0, 2.6, 0)
		elseif (id == "Frostfang" or id == "Anubis") then
			-- [Cinematic] a tamed wolf heels and fights for its owner; untamed it walks its patrol
			local w = wolves[id]
			if p and r then
				cf = wolfStep(p, id, m, r, cf, t, dt, scale(p, id))
			elseif p and w and w.owner == p then
				-- the owner is down or seated: the wolf waits where it stood, its cooldowns kept
				cancelWolf(id, true)
				if w.at then
					cf = CFrame.new(w.at) * cf.Rotation
				end
			else
				cancelWolf(id)
			end
		elseif id == "Cairn" and p and r then
			if (r.Position - cf.Position).Magnitude < cfg.Radius then
				cf = charge(p, cf, t, dt, jammed(p)) -- [Cinematic] an EMP'd owner: it follows, but no gaze or bite
			else
				wolf = nil
			end
		elseif id == "Buoy" and p then
			cf = buoy(p, cf, t)
		elseif id == "Brineback" and p and r and t >= poisonAt and not jammed(p) then
			stomp(p, cf, t)
			poisonAt = t + cfg.PoisonInterval
			nearby(p, cf.Position, cfg.PoisonRadius, function(m)
				Damage.damage(p, m, math.floor(cfg.PoisonDamage * scale(p, "Brineback")), "Brineback", cf.Position)
			end)
		end
		if m:GetAttribute("Resting") ~= rest then m:SetAttribute("Resting",rest) end
		Motion.animate(m, cf, angle)
	end
	stepHolds(t) -- [Cinematic] toss arcs, ring holds, falls
end
-- [Cinematic] Studio test hook (DevCommands /cwpetskills): every companion skill is off cooldown now.
function System.devReady(): string
	for key in ready do
		ready[key] = 0
	end
	for _, w in wolves do
		table.clear(w.ready)
	end
	local tamed = {}
	for id, p in owners do
		table.insert(tamed, id .. " (" .. p.Name .. ")")
	end
	table.sort(tamed)
	return "Companion skills ready" .. (if #tamed > 0 then ": " .. table.concat(tamed, ", ") else " (no companion tamed; Breakwater only)")
end
function System.init()
	Gate.setNonCountingSkills(CinematicConfig.NonCountingSkills) -- [Cinematic] (StatsSystem sets it too)
	Damage.addWorldHandler(hitPet)
end
function System.start()
	while task.wait(cfg.Step) do
		local ok, err = pcall(update)
		if not ok then
			clear(true)
			warn(err)
			task.wait(1)
		end
	end
end
return System
