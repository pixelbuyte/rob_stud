--!strict
-- TrapPlants: tuning and the shared placeholder builder for the three deployable trap plants
-- (Claw Cage, Cinder Pod, Bell Snare). Sold in the Shop for Credits only (never Robux), kept as a
-- consumable stack in the profile (DataService `trapPlants`), planted with Z / touch PLANT.
--
-- Server: src/server/Systems/TrapPlantSystem.luau owns every timer, hit, hold and purchase.
-- Client: src/client/Controllers/TrapPlantController.luau draws warnings, the HELD banner, the
-- deploy HUD and the shop card. Design notes: docs/blackline/TRAP_PLANTS.md.
--
-- Visuals: every plant model carries the attribute VisualKit. When a Model named after the kit
-- exists at ServerStorage.CrosswireCreatures.<kit>, the server clones it in place of the Studio-part
-- placeholder that `TrapPlants.buildVisual` makes (the same swap RoofGnawerModel uses).

local TrapPlants = {}

export type Kind = "claw" | "cinder" | "bell"

export type Item = {
	id: string,
	kind: Kind,
	name: string,
	price: number, -- Credits (never Robux)
	pack: number, -- plants granted per purchase
	holdSeconds: number?, -- claw only
	maxHp: number, -- plant HP (shots break it)
	visualKit: string,
	blurb: string,
	short: string, -- HUD chip
}

-- Bump when a price changes: a client that showed the old price is told to review it.
TrapPlants.PriceVersion = 1
TrapPlants.Order = { "claw_cage", "claw_cage_mk2", "cinder_pod", "bell_snare" }

TrapPlants.Items = {
	claw_cage = {
		id = "claw_cage",
		kind = "claw",
		name = "Claw Cage",
		price = 600,
		pack = 1,
		holdSeconds = 12,
		maxHp = 140,
		visualKit = "claw_cage",
		short = "CLAW CAGE",
		blurb = "Snaps shut on the first enemy within 5 studs and holds them for 12s. They can look, not move or fight. Teammates cut them out (hold 1.5s) or shoot the roots.",
	},
	claw_cage_mk2 = {
		id = "claw_cage_mk2",
		kind = "claw",
		name = "Claw Cage Mk II",
		price = 1200,
		pack = 1,
		holdSeconds = 16,
		maxHp = 200,
		visualKit = "claw_cage",
		short = "CLAW MK II",
		blurb = "A tougher cage: holds for 16s and the roots take more shots to break.",
	},
	cinder_pod = {
		id = "cinder_pod",
		kind = "cinder",
		name = "Cinder Pod",
		price = 450,
		pack = 1,
		maxHp = 50,
		visualKit = "cinder_pod",
		short = "CINDER POD",
		blurb = "Proximity mine. Marks 3 ember circles around an enemy, then bursts 0.8s later and leaves a short burning patch. Gaps between circles let them dodge.",
	},
	bell_snare = {
		id = "bell_snare",
		kind = "bell",
		name = "Bell Snare",
		price = 350,
		pack = 1,
		maxHp = 60,
		visualKit = "bellvine_volcanic",
		short = "BELL SNARE",
		blurb = "Rings when an enemy comes close: slows them 40% for 3s and outlines them for your team for 4s. Three rings.",
	},
} :: { [string]: Item }

-- Inventory and purchase rules --------------------------------------------------------------------
TrapPlants.MaxStack = 5 -- most of one item a profile can hold
TrapPlants.BuyCooldown = 0.5
TrapPlants.DeployCooldown = 1
TrapPlants.HelpCooldown = 4
TrapPlants.MaxOpIds = 64 -- remembered purchase op ids (a resent buy never charges twice)

-- Per-owner live caps. A plant over the cap is refused (the existing one is never replaced).
TrapPlants.MaxActive = { claw = 1, cinder = 2, bell = 2 } :: { [string]: number }

-- Placement ---------------------------------------------------------------------------------------
TrapPlants.PlaceDistance = { claw = 3.5, cinder = 2.5, bell = 1.5 } :: { [string]: number }
TrapPlants.MinSpacing = 4 -- studs between any two plants
TrapPlants.SpawnBlockRadius = 20 -- can't plant this close to an enemy team spawn
TrapPlants.MinGroundNormalY = 0.7 -- flat-ish ground only
TrapPlants.GroundProbe = 8 -- studs the ground ray looks down from the placement point

-- Lifetime (untriggered plants wither) -----------------------------------------------------------
TrapPlants.Lifetime = { claw = 60, cinder = 75, bell = 90 } :: { [string]: number }
TrapPlants.WitherFade = 1.2

-- Claw Cage ---------------------------------------------------------------------------------------
TrapPlants.Claw = {
	TriggerRadius = 5,
	VerticalTolerance = 4,
	KnotRadius = 2.6, -- root knots around the held player (the shootable parts + Cut Roots prompts)
	CutHoldSeconds = 1.5,
	CutRange = 12, -- rescuer must be this close (server check)
	PromptDistance = 8,
	SnapTime = 0.22, -- client snap tween
	PinTolerance = 0.5, -- snap the held root back if it drifts further
	ReleaseImmunity = 4, -- seconds a freed player can't be caught by another cage
}

-- Cinder Pod --------------------------------------------------------------------------------------
TrapPlants.Cinder = {
	TriggerRadius = 8,
	VerticalTolerance = 6,
	LeadSeconds = 0.7, -- circles are placed where the target is heading
	MaxLead = 10,
	Circles = 3,
	CircleRadius = 3.25,
	CircleSpacing = 9, -- centre to centre: 2.5-stud gaps between circles
	HitMargin = 0.6,
	WarnSeconds = 0.8,
	Damage = 40,
	PatchRadius = 2.2,
	PatchSeconds = 2,
	PatchTick = 0.5,
	PatchDamage = 5,
	DamageSourceId = "cinder_pod",
}

-- Bell Snare --------------------------------------------------------------------------------------
TrapPlants.Bell = {
	Radius = 9,
	SlowSeconds = 3,
	SlowFactor = 0.6, -- 40% slower
	RevealSeconds = 4,
	RearmSeconds = 5,
	Charges = 3,
}

-- On the volcano map traps are fiercer.
TrapPlants.ArenaBoost = {
	EmberIsle = { radius = 1.2, cinderDamage = 1.25, bellSlowSeconds = 3.5 },
} :: { [string]: { radius: number, cinderDamage: number, bellSlowSeconds: number } }

-- Bots shoot enemy plants they can see (server "gardener" loop).
TrapPlants.Gardener = {
	Tick = 0.3,
	Range = 45,
	FacingDot = 0.2,
	EnemyNearSkip = 25, -- a bot with an enemy this close fights the enemy instead
	EnemyNearSkipCage = 15, -- ... unless the plant is holding its teammate
	ShotInterval = 0.35,
	Spread = 0.03,
}

-- Client HUD --------------------------------------------------------------------------------------
TrapPlants.Hud = {
	TouchPlantSize = 76,
	TouchCycleSize = 52,
	TouchPosition = UDim2.new(0, 18, 0.46, 0), -- left edge, a bit above the middle
	ChipPosition = UDim2.new(0, 24, 1, -24),
	AwareRadius = 14, -- plants lean toward the nearest enemy within this
	ShopCardOrder = 1000,
}

TrapPlants.Colors = {
	Navy = Color3.fromRGB(24, 32, 58),
	NavyDark = Color3.fromRGB(14, 18, 34),
	Teal = Color3.fromRGB(40, 230, 210),
	Lava = Color3.fromRGB(255, 110, 30),
	Ember = Color3.fromRGB(255, 170, 60),
	Rock = Color3.fromRGB(38, 30, 28),
	Brown = Color3.fromRGB(96, 62, 38),
	Leaf = Color3.fromRGB(70, 140, 60),
	Stem = Color3.fromRGB(30, 34, 36),
	Root = Color3.fromRGB(20, 16, 16),
	Warning = Color3.fromRGB(255, 80, 40),
}

TrapPlants.Sounds = {
	Plant = { id = "rbxasset://sounds/action_footsteps_plastic.mp3", volume = 0.6 },
	Snap = { id = "rbxasset://sounds/swoosh.wav", volume = 0.9 },
	Mark = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 0.7 },
	Burst = { id = "rbxasset://sounds/impact_explosion_03.mp3", volume = 0.8 },
	Chime = { id = "rbxasset://sounds/electronicpingshort.wav", volume = 1, pitch = 1.6 },
	Break = { id = "rbxasset://sounds/impact_explosion_03.mp3", volume = 0.5, pitch = 1.4 },
}

-- Attribute names (plant models live in workspace.BlacklineGadgets.TrapPlants) --------------------
TrapPlants.FolderName = "TrapPlants"
TrapPlants.Attr = {
	Id = "TrapPlantId", -- on the model and its hitboxes
	Kind = "Kind",
	Item = "ItemId",
	Team = "Team",
	Owner = "OwnerId",
	State = "State", -- Armed | Holding | Spent | Withered | Broken
	Hp = "HP",
	MaxHp = "MaxHP",
	EndsAt = "EndsAt",
	VisualKit = "VisualKit",
	HeldUserId = "HeldUserId",
	HeldTeam = "HeldTeam",
	HeldName = "HeldName",
	Charges = "Charges",
	-- character attributes
	PlantHeld = "PlantHeld",
	-- player attributes
	HeldUntil = "PlantHeldUntil",
	HeldBy = "PlantHeldBy",
	CountPrefix = "TrapCount_",
}

function TrapPlants.item(id: any): Item?
	if typeof(id) ~= "string" then
		return nil
	end
	return TrapPlants.Items[id]
end

function TrapPlants.isKind(value: any): boolean
	return value == "claw" or value == "cinder" or value == "bell"
end

-- Placeholder visuals -----------------------------------------------------------------------------
-- Built from plain parts so no upload is needed. Origin is the bottom centre, front toward -Z.
-- Every part is anchored, non-colliding and non-queryable (hitboxes are added by the server).
-- Claw petals are sub-models named "Petal" whose pivot is the hinge; attributes OpenAngle /
-- ClosedAngle (radians about the hinge X axis) and HingeLocal (CFrame from the plant pivot) let the
-- client animate the snap.

local function part(parent: Instance, props: { [string]: any }): BasePart
	local shape = props.Shape
	local p: BasePart
	if props.Wedge then
		p = Instance.new("WedgePart")
	else
		local basic = Instance.new("Part")
		if shape then
			basic.Shape = shape
		end
		p = basic
	end
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = props.Shadow == true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Size = props.Size or Vector3.one
	p.CFrame = props.CFrame or CFrame.identity
	p.Color = props.Color or Color3.new(1, 1, 1)
	p.Material = props.Material or Enum.Material.SmoothPlastic
	p.Name = props.Name or "Part"
	if props.Transparency then
		p.Transparency = props.Transparency
	end
	p.Parent = parent
	return p
end

local function neon(parent: Instance, size: Vector3, cf: CFrame, color: Color3?, shape: Enum.PartType?): BasePart
	return part(parent, { Size = size, CFrame = cf, Color = color or TrapPlants.Colors.Lava, Material = Enum.Material.Neon, Name = "Glow", Shape = shape })
end

-- Lava-cracked black roots spreading from the base.
local function roots(parent: Instance, base: CFrame, count: number, reach: number, scale: number)
	local c = TrapPlants.Colors
	for i = 1, count do
		local yaw = (i / count) * math.pi * 2 + 0.3
		local cf = base * CFrame.Angles(0, yaw, 0) * CFrame.new(0, 0.18 * scale, -reach * 0.5) * CFrame.Angles(math.rad(-8), 0, 0)
		part(parent, { Name = "Root", Size = Vector3.new(0.45, 0.32, reach) * scale, CFrame = cf, Color = c.Root, Material = Enum.Material.Basalt })
		neon(parent, Vector3.new(0.12, 0.06, reach * 0.7) * scale, cf * CFrame.new(0, 0.17 * scale, 0))
	end
end

local function buildClaw(model: Model, closed: boolean, scale: number)
	local c = TrapPlants.Colors
	local base = CFrame.identity
	roots(model, base, 5, 2.4, scale)
	-- Ruffled navy collar: a ring of tilted blades.
	for i = 1, 10 do
		local yaw = (i / 10) * math.pi * 2
		local cf = base * CFrame.Angles(0, yaw, 0) * CFrame.new(0, 0.45 * scale, -0.95 * scale) * CFrame.Angles(math.rad(35), 0, 0)
		part(model, { Name = "Collar", Size = Vector3.new(0.75, 0.12, 0.7) * scale, CFrame = cf, Color = c.NavyDark })
	end
	part(model, { Name = "Core", Shape = Enum.PartType.Ball, Size = Vector3.one * 1.1 * scale, CFrame = base * CFrame.new(0, 0.5 * scale, 0), Color = c.Navy, Material = Enum.Material.Slate })
	neon(model, Vector3.one * 0.5 * scale, base * CFrame.new(0, 0.75 * scale, 0), c.Teal, Enum.PartType.Ball)
	-- Petals.
	local petals = 5
	-- The closed (holding) cage starts wide enough to curve over a standing player.
	local hingeRadius = if closed then 2.4 else 0.7 * scale
	local length = if closed then 6.2 else 1.9 * scale
	local openAngle = math.rad(-58)
	local closedAngle = math.rad(16)
	for i = 1, petals do
		local yaw = (i / petals) * math.pi * 2
		local hingeLocal = base * CFrame.Angles(0, yaw, 0) * CFrame.new(0, 0.55 * scale, -hingeRadius)
		local petal = Instance.new("Model")
		petal.Name = "Petal"
		-- Build upright around the hinge, then tilt to the starting angle.
		local lower = hingeLocal * CFrame.new(0, length * 0.3, 0)
		part(petal, { Name = "Blade", Size = Vector3.new(1.0 * scale, length * 0.6, 0.22 * scale), CFrame = lower, Color = c.Navy, Shadow = true })
		local upperHinge = hingeLocal * CFrame.new(0, length * 0.6, 0) * CFrame.Angles(math.rad(28), 0, 0)
		local upper = upperHinge * CFrame.new(0, length * 0.22, 0)
		part(petal, { Name = "Blade", Size = Vector3.new(0.8 * scale, length * 0.44, 0.2 * scale), CFrame = upper, Color = c.Navy })
		part(petal, { Name = "Tip", Wedge = true, Size = Vector3.new(0.5 * scale, 0.5 * scale, 0.2 * scale), CFrame = upperHinge * CFrame.new(0, length * 0.44 + 0.25 * scale, 0), Color = c.NavyDark })
		-- Teal trim down both edges and square studs on the outer face.
		for _, side in { -1, 1 } do
			neon(petal, Vector3.new(0.08 * scale, length * 0.58, 0.24 * scale), lower * CFrame.new(side * 0.48 * scale, 0, 0), c.Teal)
			neon(petal, Vector3.new(0.08 * scale, length * 0.42, 0.22 * scale), upper * CFrame.new(side * 0.38 * scale, 0, 0), c.Teal)
		end
		for s = 1, 2 do
			part(petal, { Name = "Stud", Size = Vector3.new(0.22, 0.22, 0.12) * scale, CFrame = lower * CFrame.new(0, (s - 1.5) * length * 0.25, -0.14 * scale), Color = c.NavyDark, Material = Enum.Material.Metal })
		end
		petal.WorldPivot = hingeLocal
		petal:SetAttribute("HingeLocal", hingeLocal)
		petal:SetAttribute("OpenAngle", openAngle)
		petal:SetAttribute("ClosedAngle", closedAngle)
		petal.Parent = model
		petal:PivotTo(hingeLocal * CFrame.Angles(if closed then closedAngle else openAngle, 0, 0))
	end
end

local function buildCinder(model: Model)
	local c = TrapPlants.Colors
	roots(model, CFrame.identity, 3, 1.8, 1)
	-- Root legs.
	for i = 1, 3 do
		local yaw = (i / 3) * math.pi * 2 + 0.5
		part(model, { Name = "Leg", Size = Vector3.new(0.35, 1.2, 0.35), CFrame = CFrame.Angles(0, yaw, 0) * CFrame.new(0, 0.5, -0.75) * CFrame.Angles(math.rad(-30), 0, 0), Color = c.Root, Material = Enum.Material.Basalt })
	end
	local bulb = CFrame.new(0, 1.35, 0)
	part(model, { Name = "Bulb", Shape = Enum.PartType.Ball, Size = Vector3.one * 2.1, CFrame = bulb, Color = c.Rock, Material = Enum.Material.Basalt, Shadow = true })
	-- Molten cracks.
	for i = 1, 4 do
		neon(model, Vector3.new(0.1, 1.6, 0.1), bulb * CFrame.Angles(0, i * 1.4, 0) * CFrame.new(0, 0, -1.02) * CFrame.Angles(0, 0, math.rad(15 * i)))
	end
	-- Carved grin on the front.
	for _, side in { -1, 1 } do
		neon(model, Vector3.new(0.38, 0.2, 0.1), bulb * CFrame.new(side * 0.42, 0.32, -1.0) * CFrame.Angles(0, 0, math.rad(side * -18)), c.Ember)
	end
	for k = -2, 2 do
		neon(model, Vector3.new(0.24, 0.14, 0.1), bulb * CFrame.new(k * 0.22, -0.2 + math.abs(k) * 0.08, -1.0), c.Ember)
	end
	-- Three cup flowers holding ember crystals.
	for i = 1, 3 do
		local yaw = (i / 3) * math.pi * 2
		local stemBase = bulb * CFrame.Angles(0, yaw, 0) * CFrame.new(0, 0.7, -0.5) * CFrame.Angles(math.rad(-25), 0, 0)
		part(model, { Name = "Stem", Size = Vector3.new(0.14, 1.1, 0.14), CFrame = stemBase * CFrame.new(0, 0.55, 0), Color = c.Brown })
		local cup = stemBase * CFrame.new(0, 1.15, 0)
		part(model, { Name = "Cup", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 0.6, 0.6), CFrame = cup * CFrame.Angles(0, 0, math.rad(90)), Color = c.Brown })
		neon(model, Vector3.new(0.28, 0.42, 0.28), cup * CFrame.new(0, 0.25, 0) * CFrame.Angles(0, math.rad(45), math.rad(12)), c.Ember)
	end
	-- Brown leaves.
	for i = 1, 4 do
		part(model, { Name = "Leaf", Size = Vector3.new(0.6, 0.06, 1.3), CFrame = CFrame.Angles(0, i * 1.57 + 0.8, 0) * CFrame.new(0, 0.35, -1.2) * CFrame.Angles(math.rad(14), 0, 0), Color = c.Brown, Material = Enum.Material.Grass })
	end
end

local function buildBell(model: Model)
	local c = TrapPlants.Colors
	roots(model, CFrame.identity, 4, 1.6, 1)
	part(model, { Name = "Crown", Shape = Enum.PartType.Ball, Size = Vector3.new(0.9, 0.9, 0.9), CFrame = CFrame.new(0, 0.35, 0), Color = c.Stem, Material = Enum.Material.Basalt })
	-- Three dark arched stems, each with a teal glowing bell hanging from the tip.
	for i = 1, 3 do
		local yaw = (i / 3) * math.pi * 2 + 0.2
		local cf = CFrame.Angles(0, yaw, 0) * CFrame.new(0, 0.5, 0)
		local segments = 4
		for s = 1, segments do
			local tilt = math.rad(-12 * s)
			cf = cf * CFrame.Angles(tilt * 0.45, 0, 0)
			local seg = cf * CFrame.new(0, 0.35, 0)
			part(model, { Name = "Stem", Size = Vector3.new(0.16, 0.75, 0.16), CFrame = seg, Color = c.Stem })
			cf = cf * CFrame.new(0, 0.7, 0)
		end
		local tip = CFrame.new(cf.Position)
		local bell = tip * CFrame.new(0, -0.45, 0)
		part(model, { Name = "BellRim", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.14, 0.75, 0.75), CFrame = bell * CFrame.new(0, -0.22, 0) * CFrame.Angles(0, 0, math.rad(90)), Color = c.Navy })
		neon(model, Vector3.new(0.58, 0.58, 0.58), bell, c.Teal, Enum.PartType.Ball)
		part(model, { Name = "Leaf", Size = Vector3.new(0.45, 0.05, 0.9), CFrame = CFrame.Angles(0, yaw + 0.6, 0) * CFrame.new(0, 0.6, -0.6) * CFrame.Angles(math.rad(20), 0, 0), Color = c.Leaf, Material = Enum.Material.Grass })
	end
end

-- Builds the placeholder Model "Visual" at the origin (bottom centre). `stage` "Holding" makes the
-- big closed claw cage that surrounds a held player.
function TrapPlants.buildVisual(kind: Kind, stage: string?): Model
	local model = Instance.new("Model")
	model.Name = "Visual"
	if kind == "claw" then
		local holding = stage == "Holding"
		buildClaw(model, holding, if holding then 1.75 else 1)
	elseif kind == "cinder" then
		buildCinder(model)
	else
		buildBell(model)
	end
	model.WorldPivot = CFrame.identity
	return model
end

return TrapPlants
