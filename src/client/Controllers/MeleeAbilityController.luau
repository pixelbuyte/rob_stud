--!strict
-- BLACKLINE melee powers, client side (docs/blackline/EQUIPMENT_SPEC.md section 3).
--
-- Input: InputController.PowerRequested (E, pad D-pad down, the touch power diamond) sends
-- MeleeAbility(aim) (aim = the camera look direction, for the server's aim assist) when the slot-3
-- melee carries a power, that melee is in hand and the power reads READY. The server decides
-- everything (MeleeAbilitySystem); this module never predicts a hit. Only the caster's own
-- animation and camera move start on the press (PowerAnimPlayer.predict, PowerCinematics.windup)
-- and are re-timed (or called off) when the server answers.
-- Skills v2 (docs/blackline/SKILLS_V2.md): the windup telegraph is drawn where the server LOCKED
-- the power (Circle centre, Line start and direction, Dash direction), so enemies see exactly where
-- it will land; the caster's clip (PowerAnimPlayer) and camera (PowerCinematics) play for players
-- and bots alike.
--
-- HUD contract:
--   MeleeAbilityController.state(): { id: string?, name: string?,
--       stage: "none" | "ready" | "windup" | "active" | "cooldown",
--       cooldownLeft: number, cooldownTotal: number, windupLeft: number }
--     id / name come from the melee in slot 3 (name = PULSE / SLAM / DASH / ERUPT) while that melee
--     is in hand; otherwise (or when it has no power) id = nil and stage "none", so the HUD shows
--     the diamond exactly while a melee with a power is in hand (cooldownLeft / cooldownTotal still
--     count down then, for the quickbar melee chip). Cooldowns keep running on the server while
--     another slot is out; drawing the melee again shows the time left.
--     Timings come from the player attributes PowerId / PowerReadyAt / PowerWindupUntil /
--     PowerActiveUntil (server time).
--   MeleeAbilityController.slotState()  the same, whether or not the melee is in hand
--   MeleeAbilityController.request()   the same as a PowerRequested press
--   MeleeAbilityController.color(id?)  the power's UI colour (Pulse amber, Slam cyan, Dash violet,
--     Erupt orange)
--
-- Effects: PowerFx(powerId, stage, userId, origin, direction, hitModels, caster, impactAt) from the
-- server, played for every caster's power (players and bots; the same impact on every client). Pieces come from
-- ReplicatedStorage.BlacklineAssets.VFX.<kit>.<Piece> when imported (the template's pivot is the
-- point where the effect begins, Blender front -Y = Roblox LookVector); until then the same shapes
-- are built from parts. Rings are sized from Powers with Config.Scale.StudsPerMeter, so the ring a
-- player sees is the area that hits. Everything is local, anchored, non-colliding, CanQuery /
-- CanTouch off, under Workspace.BlacklinePowerFx, and removed when its effect ends.

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Powers = require(Shared.Weapons.Powers)
local Gadgets = require(Shared.Weapons.Gadgets) -- Gadgets.empActive: no predicted strike while EMP'd
local Sfx = require(script.Parent.Parent.Util.Sfx)
local PowerAnimPlayer = require(script.Parent.PowerAnimPlayer)
local PowerCinematics = require(script.Parent.PowerCinematics)

type PowerDef = Powers.PowerDef

export type Stage = "none" | "ready" | "windup" | "active" | "cooldown"
export type PowerState = {
	id: string?,
	name: string?,
	stage: Stage,
	cooldownLeft: number,
	cooldownTotal: number,
	windupLeft: number,
}

local MeleeAbilityController = {}

local player = Players.LocalPlayer
local fxFolder: Folder = nil :: any

local REQUEST_HOLD = 0.35 -- seconds a sent request blocks another send (until the server answers)
local SPARK_TEXTURE = "rbxasset://textures/particles/sparkles_main.dds"
local FIRE_TEXTURE = "rbxasset://textures/particles/fire_main.dds"
local FLOOR_LIFT = 0.06 -- floor decals float this far above the floor (no z-fighting)
local RING_SEGMENTS = 36
local ARC_COUNT = 8
-- shadow_dash SlashRibbon: its pivot is the start tip; the arc centre sits at Blender
-- (2.125, 0.5694, 0) = Roblox (-2.125, 0, 0.5694) from it (vfx.json arcCenter).
local SLASH_FROM_CENTER = CFrame.new(2.125, 0, -0.5694)
local SLASH_RADIUS = 2.2
local ROCK_HEIGHT_METERS = { 0.45, 0.7, 1.0 }
local ROCK_PIECES = { "Rocks_S", "Rocks_M", "Rocks_L" }
local ROCK_COLOR = Color3.fromRGB(30, 27, 28)
local ICE_TRANSPARENCY = 0.45
local GHOST_FRACTIONS = { 0.1, 0.3, 0.5, 0.7, 0.9 } -- Phase Dash afterimages along the path

local pendingUntil = 0 -- os.clock()

----------------------------------------------------------------------------------------------
-- Lazy siblings (InputController / WeaponController / ViewmodelController require others)
----------------------------------------------------------------------------------------------

-- Loaded siblings are cached: state() runs every frame (HUD, quickbar).
local siblings: { [string]: any } = {}
local function sibling(name: string): any
	local cached = siblings[name]
	if cached ~= nil then
		return cached
	end
	local module = script.Parent:FindFirstChild(name)
	if module and module:IsA("ModuleScript") then
		local ok, loaded = pcall(require, module)
		if ok and typeof(loaded) == "table" then
			siblings[name] = loaded
			return loaded
		end
	end
	return nil
end

-- The melee weapon id in slot 3 this life (WeaponController), else the saved loadout attribute.
local function meleeWeaponId(): string?
	local weapon = sibling("WeaponController")
	if weapon and typeof(weapon.slotInfo) == "function" then
		local ok, def = pcall(weapon.slotInfo, "Melee")
		if ok and typeof(def) == "table" and typeof(def.id) == "string" then
			return def.id
		end
	end
	local attr = player:GetAttribute("Equipped_Melee")
	return if typeof(attr) == "string" then attr else nil
end

local function currentPower(): PowerDef?
	local weaponId = meleeWeaponId()
	if weaponId then
		return Powers.forWeapon(weaponId)
	end
	return Powers.get(player:GetAttribute("PowerId"))
end

local function activeSlot(): string?
	local weapon = sibling("WeaponController")
	if weapon == nil then
		return nil
	end
	local fn = weapon.activeSlot or weapon.equippedSlot
	if typeof(fn) ~= "function" then
		return nil
	end
	local ok, slot = pcall(fn)
	return if ok and typeof(slot) == "string" then slot else nil
end

local function numberAttr(name: string): number
	local value = player:GetAttribute(name)
	return if typeof(value) == "number" then value else 0
end

----------------------------------------------------------------------------------------------
-- State + request
----------------------------------------------------------------------------------------------

local function noPower(): PowerState
	return { id = nil, name = nil, stage = "none", cooldownLeft = 0, cooldownTotal = 0, windupLeft = 0 }
end

-- The slot-3 power whether or not its melee is in hand (quickbar chips, tooltips).
function MeleeAbilityController.slotState(): PowerState
	local def = currentPower()
	if def == nil then
		return noPower()
	end
	local t = workspace:GetServerTimeNow()
	local same = player:GetAttribute("PowerId") == def.id
	local readyAt = if same then numberAttr("PowerReadyAt") else 0
	local windupUntil = if same then numberAttr("PowerWindupUntil") else 0
	local activeUntil = if same then numberAttr("PowerActiveUntil") else 0
	local stage: Stage
	if t < windupUntil then
		stage = "windup"
	elseif t < activeUntil then
		stage = "active"
	elseif t < readyAt then
		stage = "cooldown"
	else
		stage = "ready"
	end
	return {
		id = def.id,
		name = def.name,
		stage = stage,
		cooldownLeft = math.max(0, readyAt - t),
		cooldownTotal = def.cooldown,
		windupLeft = math.max(0, windupUntil - t),
	}
end

-- The HUD power diamond: the slot-3 power while its melee is in hand, else id nil / "none".
-- With another slot out: id nil / stage "none" (no diamond), but cooldownLeft / cooldownTotal still
-- report the slot-3 power, because WeaponController.quickbar() reads them for the melee chip and
-- the cooldown keeps running while another slot is out (EQUIPMENT_SPEC.md section 2).
-- False while WeaponController reports no melee in slot 3 (not armed: HQ, results, spectating).
local function meleeArmed(): boolean
	local weapon = sibling("WeaponController")
	if weapon == nil or typeof(weapon.slotInfo) ~= "function" then
		return true -- unknown: let the server decide
	end
	local ok, def = pcall(weapon.slotInfo, "Melee")
	return ok and typeof(def) == "table"
end

function MeleeAbilityController.state(): PowerState
	local s = MeleeAbilityController.slotState()
	local slot = activeSlot()
	if not meleeArmed() then
		return noPower()
	end
	if slot ~= nil and slot ~= "Melee" then
		local hidden = noPower()
		hidden.cooldownLeft = s.cooldownLeft
		hidden.cooldownTotal = if s.id ~= nil then s.cooldownTotal else 0
		return hidden
	end
	return s
end

function MeleeAbilityController.color(id: string?): Color3
	local def = Powers.get(id) or currentPower()
	return if def then def.color else Color3.fromRGB(242, 238, 230)
end

function MeleeAbilityController.request()
	local s = MeleeAbilityController.slotState()
	if s.id == nil or s.stage ~= "ready" then
		return
	end
	if activeSlot() ~= "Melee" then
		return -- the power works only while its melee is in hand
	end
	-- The server refuses these (MeleeAbilitySystem): don't play a predicted strike for them.
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if character == nil or humanoid == nil or humanoid.Health <= 0 or character:GetAttribute("Downed") or character:GetAttribute("BellvineHeld") or character:GetAttribute("DragonRider") then
		return
	end
	if Gadgets.empActive(character, workspace:GetServerTimeNow()) then
		return -- an EMP Overcharge shuts powers off (the server refuses the request)
	end
	local power = Powers.get(s.id)
	if power and power.shape == "Dash" and humanoid.SeatPart ~= nil then
		return
	end
	local clock = os.clock()
	if clock < pendingUntil then
		return
	end
	pendingUntil = clock + REQUEST_HOLD
	local camera = workspace.CurrentCamera
	Net.event("MeleeAbility"):FireServer(if camera then camera.CFrame.LookVector else nil)
	-- The caster's own clip and camera move start now; the server's windup re-times them.
	local def = Powers.get(s.id)
	if def then
		PowerAnimPlayer.predict(def.id)
		PowerCinematics.windup(def, def.windup, true)
	end
end

----------------------------------------------------------------------------------------------
-- Effect plumbing
----------------------------------------------------------------------------------------------

local function easeOut(t: number): number
	local u = 1 - math.clamp(t, 0, 1)
	return 1 - u * u * u
end

local function flatOf(direction: Vector3): Vector3
	local flat = Vector3.new(direction.X, 0, direction.Z)
	if flat.Magnitude < 1e-3 then
		return Vector3.new(0, 0, -1)
	end
	return flat.Unit
end

local function cosmetic(part: BasePart)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
end

local function newPart(name: string, size: Vector3, cframe: CFrame, color: Color3, transparency: number, material: Enum.Material?, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Name = name
	if shape then
		p.Shape = shape
	end
	cosmetic(p)
	p.Material = material or Enum.Material.Neon
	p.Color = color
	p.Transparency = transparency
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Size = size
	p.CFrame = cframe
	return p
end

-- One frame loop drives every effect. An animation stops early when its owner leaves the tree.
type Anim = {
	owner: Instance,
	started: number,
	delay: number,
	duration: number,
	step: (t: number) -> (),
	done: (() -> ())?,
}
local anims: { Anim } = {}

local function animate(owner: Instance, duration: number, step: (t: number) -> (), done: (() -> ())?, delay: number?)
	table.insert(anims, {
		owner = owner,
		started = os.clock(),
		delay = delay or 0,
		duration = math.max(duration, 1e-3),
		step = step,
		done = done,
	})
end

local function runAnims()
	local clock = os.clock()
	local i = 1
	while i <= #anims do
		local a = anims[i]
		local finished = a.owner.Parent == nil
		if not finished then
			local elapsed = clock - a.started - a.delay
			if elapsed >= 0 then
				local t = math.min(1, elapsed / a.duration)
				local ok, err = pcall(a.step, t)
				if not ok then
					warn("[Blackline] power effect step failed:", err)
					finished = true
				elseif t >= 1 then
					finished = true
				end
			end
		end
		if finished then
			table.remove(anims, i)
			local done = a.done
			if done then
				pcall(done)
			end
		else
			i += 1
		end
	end
end

-- A container for one effect, removed by Debris after `life` seconds at the latest.
local function newHolder(name: string, life: number): Model
	local holder = Instance.new("Model")
	holder.Name = name
	holder.Parent = fxFolder
	Debris:AddItem(holder, life)
	return holder
end

local function flash(holder: Instance, at: Vector3, color: Color3, brightness: number, range: number, seconds: number)
	local host = newPart("Flash", Vector3.new(0.2, 0.2, 0.2), CFrame.new(at), color, 1)
	host.Parent = holder
	local light = Instance.new("PointLight")
	light.Color = color
	light.Brightness = brightness
	light.Range = range
	light.Shadows = false
	light.Parent = host
	animate(host, seconds, function(t)
		light.Brightness = brightness * (1 - t)
	end, function()
		host:Destroy()
	end)
end

local function burst(holder: Instance, at: CFrame, color: Color3, count: number, speed: NumberRange, life: NumberRange, spread: number, size: number, texture: string?, lift: number?)
	local host = newPart("Burst", Vector3.new(0.3, 0.3, 0.3), at, color, 1)
	host.Parent = holder
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = texture or SPARK_TEXTURE
	emitter.Color = ColorSequence.new(color)
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.Speed = speed
	emitter.Lifetime = life
	emitter.SpreadAngle = Vector2.new(spread, spread)
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, size), NumberSequenceKeypoint.new(1, 0) })
	emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
	emitter.Acceleration = Vector3.new(0, lift or -20, 0)
	emitter.Drag = 3
	emitter.Rate = 0
	emitter.Enabled = false
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Parent = host
	emitter:Emit(count)
	Debris:AddItem(host, life.Max + 0.3)
end

----------------------------------------------------------------------------------------------
-- Pieces: an imported kit piece or the part-built stand-in, scaled about its pivot
----------------------------------------------------------------------------------------------

type Entry = {
	part: BasePart,
	size: Vector3,
	offset: CFrame, -- the part relative to the pivot
	transparency: number,
}
type Piece = { model: Model, entries: { Entry } }

local function kitTemplate(kit: string, name: string): Instance?
	local assets = ReplicatedStorage:FindFirstChild("BlacklineAssets")
	local vfx = if assets then assets:FindFirstChild("VFX") else nil
	local folder = if vfx then vfx:FindFirstChild(kit) else nil
	return if folder then folder:FindFirstChild(name) else nil
end

local function toPiece(source: Instance, pivot: CFrame?, parent: Instance): Piece?
	local model: Model? = nil
	local origin: CFrame = CFrame.identity
	if source:IsA("Model") then
		model = source
		origin = pivot or source:GetPivot()
	elseif source:IsA("BasePart") then
		local wrapper = Instance.new("Model")
		wrapper.Name = source.Name
		origin = pivot or source:GetPivot()
		source.Parent = wrapper
		model = wrapper
	end
	if model == nil then
		source:Destroy()
		return nil
	end
	local entries: { Entry } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			cosmetic(d)
			table.insert(entries, { part = d, size = d.Size, offset = origin:ToObjectSpace(d.CFrame), transparency = d.Transparency })
		elseif d:IsA("BaseScript") or d:IsA("Sound") then
			d:Destroy()
		end
	end
	if #entries == 0 then
		model:Destroy()
		return nil
	end
	model.Parent = parent
	return { model = model, entries = entries }
end

local function makePiece(parent: Instance, kit: string, name: string, fallback: () -> Model): Piece?
	local template = kitTemplate(kit, name)
	if template then
		local piece = toPiece(template:Clone(), nil, parent)
		if piece then
			return piece
		end
	end
	return toPiece(fallback(), CFrame.identity, parent)
end

-- Scale of a part-local axis when the piece is scaled by `s` in pivot space.
local function axisScale(axis: Vector3, s: Vector3): number
	return math.sqrt((axis.X * s.X) ^ 2 + (axis.Y * s.Y) ^ 2 + (axis.Z * s.Z) ^ 2)
end

local function place(piece: Piece, cframe: CFrame, scale: Vector3?)
	local s = scale or Vector3.one
	for _, e in piece.entries do
		local o = e.offset
		e.part.Size = e.size * Vector3.new(axisScale(o.XVector, s), axisScale(o.YVector, s), axisScale(o.ZVector, s))
		e.part.CFrame = cframe * CFrame.new(o.Position * s) * o.Rotation
	end
end

-- 0 = as modelled, 1 = invisible.
local function fade(piece: Piece, alpha: number)
	local a = math.clamp(alpha, 0, 1)
	for _, e in piece.entries do
		e.part.Transparency = e.transparency + (1 - e.transparency) * a
	end
end

-- Rings: the kit strip (modelled at radius 1, scaled in X and Z) or segments at a fixed width.
type Ring = { set: (center: Vector3, radius: number, transparency: number) -> () }

local function makeRing(parent: Instance, kit: string?, pieceName: string?, color: Color3, width: number, height: number, segmented: boolean): Ring
	if kit and pieceName then
		local template = kitTemplate(kit, pieceName)
		if template then
			local piece = toPiece(template:Clone(), nil, parent)
			if piece then
				local p: Piece = piece
				return {
					set = function(center: Vector3, radius: number, transparency: number)
						place(p, CFrame.new(center + Vector3.new(0, FLOOR_LIFT, 0)), Vector3.new(radius, 1, radius))
						fade(p, transparency)
					end,
				}
			end
		end
	end
	local model = Instance.new("Model")
	model.Name = "Ring"
	local parts: { Part } = {}
	for i = 1, RING_SEGMENTS do
		local seg = newPart("Seg", Vector3.new(width, height, 1), CFrame.identity, color, 1)
		seg.Parent = model
		parts[i] = seg
	end
	model.Parent = parent
	local fill = if segmented then 0.78 else 1.06
	return {
		set = function(center: Vector3, radius: number, transparency: number)
			local r = math.max(radius, 0.05)
			local length = math.max(2 * math.pi * r / RING_SEGMENTS * fill, 0.05)
			for i, seg in parts do
				local a = (i - 0.5) / RING_SEGMENTS * 2 * math.pi
				local pos = center + Vector3.new(math.cos(a) * r, FLOOR_LIFT + height / 2, math.sin(a) * r)
				seg.Size = Vector3.new(width, height, length)
				seg.CFrame = CFrame.lookAt(pos, pos + Vector3.new(-math.sin(a), 0, math.cos(a)))
				seg.Transparency = transparency
			end
		end,
	}
end

----------------------------------------------------------------------------------------------
-- Part-built stand-ins (same pivot and unit size as the Blender pieces)
----------------------------------------------------------------------------------------------

local function modelOf(name: string, parts: { BasePart }): Model
	local model = Instance.new("Model")
	model.Name = name
	for _, p in parts do
		p.Parent = model
	end
	model.WorldPivot = CFrame.identity
	return model
end

-- A thin bar between two points (pivot space).
local function bar(a: Vector3, b: Vector3, thickness: Vector2, color: Color3, transparency: number, material: Enum.Material?): Part
	local d = b - a
	local mid = a + d / 2
	return newPart("Bar", Vector3.new(thickness.X, thickness.Y, math.max(d.Magnitude, 0.02)), CFrame.lookAt(mid, b), color, transparency, material)
end

-- Flat disk, radius 1 (ContactDisk / Ring base).
local function diskModel(color: Color3, transparency: number): Model
	local disk = newPart("Disk", Vector3.new(0.06, 2, 2), CFrame.Angles(0, 0, math.pi / 2), color, transparency, Enum.Material.Neon, Enum.PartType.Cylinder)
	return modelOf("Disk", { disk })
end

-- Radiant star of flat rays, radius 1 (SparkCard).
local function sparkStarModel(color: Color3): Model
	local parts: { BasePart } = {}
	for i = 1, 10 do
		local a = i / 10 * 2 * math.pi
		local reach = if i % 2 == 0 then 1 else 0.6
		table.insert(parts, bar(Vector3.zero, Vector3.new(math.cos(a), 0, math.sin(a)) * reach, Vector2.new(0.06, 0.02), color, 0.1))
	end
	return modelOf("SparkCard", parts)
end

-- Zigzag bolt from the pivot along -Z, 3 studs long, under 0.5 studs high (LightningRibbon).
local function lightningModel(color: Color3): Model
	local parts: { BasePart } = {}
	local points = { Vector3.new(0, 0.05, 0) }
	for k = 1, 5 do
		table.insert(points, Vector3.new((math.random() - 0.5) * 0.7, 0.05 + math.random() * 0.35, -k * 0.6))
	end
	for k = 1, #points - 1 do
		table.insert(parts, bar(points[k], points[k + 1], Vector2.new(0.07, 0.07), color, 0))
	end
	return modelOf("LightningRibbon", parts)
end

-- Floor cracks inside radius 1 (CrackCard).
local function cracksModel(color: Color3, branches: number): Model
	local parts: { BasePart } = {}
	for i = 1, branches do
		local a = (i + math.random() * 0.6) / branches * 2 * math.pi
		local reach = 0.55 + math.random() * 0.45
		local mid = Vector3.new(math.cos(a), 0, math.sin(a)) * (reach * 0.55)
		local tip = Vector3.new(math.cos(a + (math.random() - 0.5) * 0.4), 0, math.sin(a + (math.random() - 0.5) * 0.4)) * reach
		table.insert(parts, bar(Vector3.zero, mid, Vector2.new(0.025, 0.01), color, 0.05))
		table.insert(parts, bar(mid, tip, Vector2.new(0.02, 0.01), color, 0.1))
		local fork = a + (if math.random() < 0.5 then 0.6 else -0.6)
		table.insert(parts, bar(mid, mid + Vector3.new(math.cos(fork), 0, math.sin(fork)) * (reach * 0.3), Vector2.new(0.015, 0.01), color, 0.2))
	end
	return modelOf("CrackCard", parts)
end

-- Ice shard, base centre on the floor, leaning toward -Z (Wedge_S / M / L).
local function wedgeModel(heightStuds: number, ice: Color3, core: Color3): Model
	local tilt = CFrame.Angles(-math.rad(18), 0, 0)
	local width = heightStuds * 0.42
	local shell = newPart("Wedge", Vector3.new(width, heightStuds, width), tilt * CFrame.new(0, heightStuds / 2, 0) * CFrame.Angles(0, math.pi / 4, 0), ice, ICE_TRANSPARENCY, Enum.Material.Glass)
	local inner = newPart("Wedge_Core", Vector3.new(width * 0.4, heightStuds * 0.8, width * 0.4), tilt * CFrame.new(0, heightStuds * 0.42, 0) * CFrame.Angles(0, math.pi / 4, 0), core, 0)
	return modelOf("Wedge", { shell, inner })
end

local function chipModel(ice: Color3): Model
	local chip = newPart("IceChip", Vector3.new(0.35, 0.3, 0.3), CFrame.Angles(math.random() * 3, math.random() * 3, 0), ice, ICE_TRANSPARENCY, Enum.Material.Glass)
	return modelOf("IceChip", { chip })
end

-- Spike cluster, base centre on the floor, with a glowing lava pool (Rocks_S / M / L).
local function rocksModel(heightStuds: number, lava: Color3): Model
	local parts: { BasePart } = {}
	local spread = heightStuds * 0.6
	for i = 1, 5 do
		local h = heightStuds * (if i == 1 then 1 else 0.45 + math.random() * 0.4)
		local w = h * 0.38
		local offset = if i == 1 then Vector3.zero else Vector3.new((math.random() - 0.5) * spread, 0, (math.random() - 0.5) * spread)
		local lean = CFrame.Angles((math.random() - 0.5) * 0.6, math.random() * math.pi, (math.random() - 0.5) * 0.6)
		table.insert(parts, newPart("Rock", Vector3.new(w, h, w), CFrame.new(offset) * lean * CFrame.new(0, h / 2, 0), ROCK_COLOR, 0, Enum.Material.Slate))
	end
	local pool = newPart("Rocks_Glow", Vector3.new(0.05, spread * 1.6, spread * 1.6), CFrame.new(0, 0.04, 0) * CFrame.Angles(0, 0, math.pi / 2), lava, 0.1, Enum.Material.Neon, Enum.PartType.Cylinder)
	table.insert(parts, pool)
	return modelOf("Rocks", parts)
end

-- Crossed blades from the pivot along -Z, 1 stud long (TrailStrip; scale Z to the dash length).
local function trailModel(color: Color3): Model
	local flat = newPart("TrailFlat", Vector3.new(0.4, 0.03, 1), CFrame.new(0, 0, -0.5), color, 0.45)
	local tall = newPart("TrailTall", Vector3.new(0.03, 0.4, 1), CFrame.new(0, 0, -0.5), color, 0.45)
	return modelOf("TrailStrip", { flat, tall })
end

-- Crescent around SLASH arc centre, pivot at the start tip on the right (SlashRibbon).
local function slashModel(color: Color3): Model
	local parts: { BasePart } = {}
	local center = SLASH_FROM_CENTER:Inverse().Position -- arc centre in pivot space
	local count = 10
	local previous: Vector3? = nil
	for k = 0, count do
		local theta = math.rad(75 - 150 * k / count)
		local p = center + Vector3.new(math.sin(theta) * SLASH_RADIUS, 0, -math.cos(theta) * SLASH_RADIUS)
		if previous then
			local thick = 0.08 + 0.22 * math.sin(math.pi * k / count)
			table.insert(parts, bar(previous, p, Vector2.new(0.05, thick), color, 0.2))
		end
		previous = p
	end
	return modelOf("SlashRibbon", parts)
end

----------------------------------------------------------------------------------------------
-- Shared bits: following the caster, the weapon glow, the floor under a point
----------------------------------------------------------------------------------------------

local function rootOf(caster: Model?): BasePart?
	local root = if caster then caster:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

-- Phase Dash: the server locks the direction but dashes from wherever the caster is at the end of
-- the windup, so the lane preview follows the caster's position (never its turning).
local function follower(caster: Model?, origin: Vector3, direction: Vector3): () -> (Vector3, Vector3)
	local flat0 = flatOf(direction)
	local root = rootOf(caster)
	if root == nil then
		return function()
			return origin, flat0
		end
	end
	local r: BasePart = root
	local rootStart = r.Position
	return function()
		if r.Parent == nil then
			return origin, flat0
		end
		local p = r.Position
		return origin + Vector3.new(p.X - rootStart.X, p.Y - rootStart.Y, p.Z - rootStart.Z), flat0
	end
end

local function viewmodelPoint(): CFrame
	local viewmodel = sibling("ViewmodelController")
	if viewmodel and typeof(viewmodel.muzzle) == "function" then
		local ok, at = pcall(viewmodel.muzzle)
		if ok and typeof(at) == "CFrame" then
			return at
		end
	end
	local camera = workspace.CurrentCamera
	return if camera then camera.CFrame * CFrame.new(0.9, -0.85, -2.2) else CFrame.identity
end

-- A charge glow on the weapon: the first-person viewmodel for the local player, the right hand
-- (where the world weapon sits) for everyone else.
local function chargeGlow(holder: Instance, caster: Model?, def: PowerDef, seconds: number)
	if caster ~= nil and caster == player.Character then
		local ball = newPart("Charge", Vector3.new(0.3, 0.3, 0.3), viewmodelPoint(), def.color, 0.25, Enum.Material.Neon, Enum.PartType.Ball)
		ball.Parent = holder
		local light = Instance.new("PointLight")
		light.Color = def.color
		light.Range = 6
		light.Brightness = 1
		light.Shadows = false
		light.Parent = ball
		animate(ball, seconds, function(t)
			local pulse = 0.5 + 0.5 * math.sin(t * seconds * 30)
			ball.CFrame = viewmodelPoint()
			ball.Size = Vector3.one * (0.18 + 0.22 * t + 0.05 * pulse)
			light.Brightness = 1 + 3 * t
		end, function()
			ball:Destroy()
		end)
		return
	end
	local character = caster
	local found = if character then (character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm")) else nil
	local hand: BasePart? = nil
	if found and found:IsA("BasePart") then
		hand = found
	end
	if hand == nil then
		return
	end
	local attachment = Instance.new("Attachment")
	attachment.Name = "BlacklinePowerCharge"
	attachment.Position = Vector3.new(0, -hand.Size.Y / 2, 0)
	local light = Instance.new("PointLight")
	light.Color = def.color
	light.Range = 8
	light.Brightness = 2.5
	light.Shadows = false
	light.Parent = attachment
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = SPARK_TEXTURE
	emitter.Color = ColorSequence.new(def.color)
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.Rate = 45
	emitter.Lifetime = NumberRange.new(0.15, 0.3)
	emitter.Speed = NumberRange.new(1, 3)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0) })
	emitter.Parent = attachment
	attachment.Parent = hand
	Debris:AddItem(attachment, seconds + 0.1)
end

local function clientFloor(at: Vector3): Vector3?
	local list: { Instance } = { fxFolder }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(list, other.Character)
		end
	end
	for _, name in { "CrosswireBots", "CrosswireDummies", "CrosswireRuntime", "BlacklineGadgets" } do
		local f = workspace:FindFirstChild(name)
		if f then
			table.insert(list, f)
		end
	end
	local camera = workspace.CurrentCamera
	if camera then
		table.insert(list, camera)
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = list
	params.RespectCanCollide = true
	params.IgnoreWater = true
	local hit = workspace:Raycast(at + Vector3.new(0, 3, 0), Vector3.new(0, -6, 0), params)
	return if hit then hit.Position else nil
end

local function frostOutline(model: Model, def: PowerDef)
	if model.Parent == nil or model == player.Character then
		return -- your own body is hidden in first person; the vignette (StatusController) shows it
	end
	local highlight = Instance.new("Highlight")
	highlight.Name = "BlacklineFrost"
	highlight.FillColor = def.accent
	highlight.FillTransparency = 0.7
	highlight.OutlineColor = Color3.fromRGB(205, 245, 255)
	highlight.OutlineTransparency = 0
	highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	highlight.Adornee = model
	highlight.Parent = model
	local hold = def.slowSeconds or 1
	local total = hold + 0.3
	animate(highlight, total, function(t)
		local f = math.clamp((t * total - hold) / 0.3, 0, 1)
		highlight.FillTransparency = 0.7 + 0.3 * f
		highlight.OutlineTransparency = f
	end, function()
		highlight:Destroy()
	end)
	Debris:AddItem(highlight, total + 0.5)
end

----------------------------------------------------------------------------------------------
-- Windup
----------------------------------------------------------------------------------------------

-- Keyed by the caster's model (players and bots), or the UserId when the model is unknown.
local windups: { [any]: Model } = {}

local function stopWindup(key: any)
	local holder = windups[key]
	if holder then
		windups[key] = nil
		holder:Destroy()
	end
end

-- The telegraph every client sees during the windup, drawn where the server locked the power.
local function playWindup(def: PowerDef, caster: Model?, key: any, origin: Vector3, direction: Vector3, seconds: number)
	stopWindup(key)
	-- The impact normally replaces it; a windup the server calls off (melee put away, Core picked
	-- up) sends no impact, so the warning must not outlive the windup by much.
	local holder = newHolder("Windup_" .. def.id, seconds + 0.4)
	windups[key] = holder
	-- A windup with no impact (caster killed mid-windup) ends by Debris: drop its entry too, so the
	-- table never keeps a dead character's Model alive.
	holder.Destroying:Connect(function()
		if windups[key] == holder then
			windups[key] = nil
		end
	end)
	chargeGlow(holder, caster, def, seconds)
	Sfx.play("Equip", origin, 0.8)

	if def.shape == "Circle" then
		-- The exact hit area: a faint fill, a bright edge, and an inner ring that closes on the edge
		-- as the impact nears (a timer anyone can read).
		local radius = Powers.studs(def.radius or 0)
		local edge = makeRing(holder, def.kit, "RingStrip", def.color, 0.4, 0.08, false)
		local timer = makeRing(holder, nil, nil, def.accent, 0.22, 0.06, true)
		local fill = newPart("Fill", Vector3.new(0.05, radius * 2, radius * 2), CFrame.new(origin + Vector3.new(0, FLOOR_LIFT * 0.5, 0)) * CFrame.Angles(0, 0, math.pi / 2), def.color, 0.9, Enum.Material.Neon, Enum.PartType.Cylinder)
		fill.Parent = holder
		animate(holder, seconds, function(t)
			local pulse = 0.5 + 0.5 * math.sin(t * seconds * 18)
			edge.set(origin, radius, 0.3 - 0.2 * t - 0.1 * pulse)
			timer.set(origin, math.max(radius * t, 0.2), 0.35)
			fill.Transparency = 0.9 - 0.15 * t
		end)
	elseif def.shape == "Line" then
		-- One ring per eruption, at the server's spacing and size, lighting up in order.
		local flat = flatOf(direction)
		local radius = Powers.studs(def.pulseRadius or 1)
		local pulses = math.max(1, def.pulses or 1)
		local rings: { Ring } = {}
		local centres: { Vector3 } = {}
		for k = 1, pulses do
			local at = origin + flat * Powers.pulseAlong(def, k)
			centres[k] = clientFloor(at) or at
			rings[k] = makeRing(holder, def.kit, "Ring", def.color, 0.28, 0.06, false)
		end
		animate(holder, seconds, function(t)
			for k, ring in rings do
				local lit = math.clamp(t * pulses - (k - 1) * 0.5, 0, 1)
				ring.set(centres[k], radius, 0.75 - 0.45 * lit)
			end
		end)
	else -- Dash: a dark swirl at the feet and the lane (fixed direction) growing ahead
		local follow = follower(caster, origin, direction)
		local length = math.max(direction.Magnitude, 0.01)
		local width = Powers.studs(def.width or 1)
		local swirl = makeRing(holder, nil, nil, def.accent, 0.3, 0.06, true)
		local lane = newPart("Lane", Vector3.new(width, 0.04, 0.1), CFrame.identity, def.color, 1)
		lane.Parent = holder
		burst(holder, CFrame.new(origin + Vector3.new(0, 0.2, 0)), def.accent, 18, NumberRange.new(2, 5), NumberRange.new(0.25, 0.45), 60, 0.4, SPARK_TEXTURE, 4)
		animate(holder, seconds, function(t)
			local start, flat = follow()
			swirl.set(start, Powers.studs(0.45 + 0.35 * (1 - t)), 0.25)
			local reach = length * easeOut(t)
			local centre = start + flat * (reach / 2) + Vector3.new(0, FLOOR_LIFT, 0)
			lane.Size = Vector3.new(width, 0.04, math.max(reach, 0.05))
			lane.CFrame = CFrame.lookAt(centre, centre + flat)
			lane.Transparency = 0.8 - 0.25 * t
		end)
	end
end

----------------------------------------------------------------------------------------------
-- Impacts
----------------------------------------------------------------------------------------------

local function kineticPulse(def: PowerDef, origin: Vector3)
	local radius = Powers.studs(def.radius or 5)
	local expand, hold, out = 0.2, 0.15, 0.35
	local total = expand + hold + out
	local holder = newHolder("KineticPulse", total + 1)
	local floor = CFrame.new(origin + Vector3.new(0, FLOOR_LIFT, 0))
	Sfx.play(def.impactSound, origin, 1)
	Sfx.play("Hit", origin, 0.8)
	-- The contact flash at the baton tip: the strongest flash, and brief.
	flash(holder, origin + Vector3.new(0, 1.2, 0), Color3.fromRGB(255, 233, 176), 8, 22, 0.15)
	local disk = makePiece(holder, def.kit, "ContactDisk", function()
		return diskModel(Color3.fromRGB(255, 233, 176), 0.15)
	end)
	if disk then
		local d: Piece = disk
		animate(holder, 0.12, function(t)
			place(d, floor, Vector3.new(2.2, 1, 2.2) * (1 + 0.4 * t))
			fade(d, t)
		end)
	end
	local spark = makePiece(holder, def.kit, "SparkCard", function()
		return sparkStarModel(def.color)
	end)
	if spark then
		local s: Piece = spark
		animate(holder, 0.3, function(t)
			place(s, floor * CFrame.Angles(0, t * 0.6, 0), Vector3.one * (1.5 + 2.5 * t))
			fade(s, t)
		end)
	end
	burst(holder, floor, def.color, 40, NumberRange.new(18, 32), NumberRange.new(0.2, 0.4), 70, 0.35, SPARK_TEXTURE, -30)
	-- The amber ring expands to exactly the radius; blue-white arcs ride it near the floor.
	local ring = makeRing(holder, def.kit, "RingStrip", def.color, 0.55, 0.12, true)
	local arcs: { Piece } = {}
	for _ = 1, ARC_COUNT do
		local arc = makePiece(holder, def.kit, "LightningRibbon", function()
			return lightningModel(def.accent)
		end)
		if arc then
			table.insert(arcs, arc)
		end
	end
	animate(holder, total, function(t)
		local time = t * total
		local r = if time < expand then radius * (0.15 + 0.85 * easeOut(time / expand)) else radius
		local alpha = if time < expand + hold then 0 else (time - expand - hold) / out
		ring.set(origin, r, alpha)
		for i, arc in arcs do
			local a = i / #arcs * 2 * math.pi + time * 1.5
			local p = origin + Vector3.new(math.cos(a) * r, FLOOR_LIFT, math.sin(a) * r)
			local tangent = Vector3.new(-math.sin(a), 0, math.cos(a))
			place(arc, CFrame.lookAt(p, p + tangent), Vector3.new(1, 1, 0.8 + math.random() * 0.5))
			fade(arc, if math.random() < 0.25 then 1 else alpha)
		end
	end, function()
		holder:Destroy()
	end)
end

type Shard = { piece: Piece, cf: CFrame, height: number, delay: number, scale: number }
type Chip = { piece: Piece, dir: Vector3, dist: number, peak: number, spin: CFrame }

local function glacialSlam(def: PowerDef, origin: Vector3, hits: { Model })
	local radius = Powers.studs(def.radius or 5)
	local total = 1.3
	local holder = newHolder("GlacialSlam", total + 1)
	Sfx.play(def.impactSound, origin, 1)
	Sfx.play("Hit", origin, 0.6)
	flash(holder, origin + Vector3.new(0, 1.5, 0), def.color, 6, 20, 0.2)
	local ring = makeRing(holder, def.kit, "RingStrip", def.color, 0.45, 0.1, false)
	local crack = makePiece(holder, def.kit, "CrackCard", function()
		return cracksModel(def.color, 11)
	end)
	-- The ice crown: tall shards stay close to the impact, a short outward wave.
	local shards: { Shard } = {}
	local layers = {
		{ name = "Wedge_L", count = 5, ring = 0.45, height = 1.3 },
		{ name = "Wedge_M", count = 7, ring = 1.1, height = 0.9 },
		{ name = "Wedge_S", count = 9, ring = 1.8, height = 0.5 },
	}
	for index, layer in layers do
		for k = 1, layer.count do
			local a = (k / layer.count + index * 0.13 + (math.random() - 0.5) * 0.05) * 2 * math.pi
			local outward = Vector3.new(math.cos(a), 0, math.sin(a))
			local base = origin + outward * Powers.studs(layer.ring)
			local heightStuds = Powers.studs(layer.height)
			local piece = makePiece(holder, def.kit, layer.name, function()
				return wedgeModel(heightStuds, def.accent, def.color)
			end)
			if piece then
				local scale = 0.85 + math.random() * 0.3
				table.insert(shards, {
					piece = piece,
					cf = CFrame.lookAt(base, base + outward) * CFrame.Angles(0, 0, (math.random() - 0.5) * 0.3),
					height = heightStuds * scale,
					delay = layer.ring * 0.06,
					scale = scale,
				})
				fade(piece, 1)
			end
		end
	end
	-- A small burst of ice chips.
	local chips: { Chip } = {}
	for _ = 1, 10 do
		local piece = makePiece(holder, def.kit, "IceChip", function()
			return chipModel(def.accent)
		end)
		if piece then
			local a = math.random() * 2 * math.pi
			table.insert(chips, {
				piece = piece,
				dir = Vector3.new(math.cos(a), 0, math.sin(a)),
				dist = Powers.studs(0.8 + math.random() * 1.4),
				peak = 1 + math.random() * 2,
				spin = CFrame.Angles(math.random() * 6, math.random() * 6, 0),
			})
		end
	end
	burst(holder, CFrame.new(origin + Vector3.new(0, 0.3, 0)), def.accent, 24, NumberRange.new(8, 16), NumberRange.new(0.3, 0.6), 60, 0.3, SPARK_TEXTURE, -25)
	for _, model in hits do
		frostOutline(model, def)
	end
	animate(holder, total, function(t)
		local time = t * total
		ring.set(origin, radius * (0.2 + 0.8 * easeOut(math.min(1, time / 0.25))), if time < 0.4 then 0 else math.min(1, (time - 0.4) / 0.5))
		if crack then
			place(crack, CFrame.new(origin + Vector3.new(0, FLOOR_LIFT, 0)), Vector3.new(radius * 0.75, 1, radius * 0.75))
			fade(crack, if time < 0.1 then 0 else math.min(1, (time - 0.1) / 0.9))
		end
		for _, shard in shards do
			local local_t = time - shard.delay
			if local_t < 0 then
				fade(shard.piece, 1)
			else
				local rise = easeOut(local_t / 0.12)
				local sink = math.clamp((local_t - 0.75) / 0.35, 0, 1)
				local up = math.max(rise - sink, 0)
				place(shard.piece, shard.cf * CFrame.new(0, -shard.height * (1 - up), 0), Vector3.one * shard.scale)
				fade(shard.piece, sink)
			end
		end
		local chipT = math.min(1, time / 0.55)
		for _, chip in chips do
			local p = origin + chip.dir * (chip.dist * chipT) + Vector3.new(0, 0.3 + 4 * chip.peak * chipT * (1 - chipT), 0)
			place(chip.piece, CFrame.new(p) * chip.spin * CFrame.Angles(chipT * 4, 0, 0), Vector3.one)
			fade(chip.piece, math.max(0, (time - 0.45) / 0.2))
		end
	end, function()
		holder:Destroy()
	end)
end

type GhostPart = { offset: CFrame, size: Vector3 }

-- The dasher's body pose relative to its root (or a plain blocky figure).
local function ghostShape(caster: Model?): { GhostPart }
	local out: { GhostPart } = {}
	local character = caster
	local root = rootOf(caster)
	if character and root then
		for _, child in character:GetChildren() do
			if child:IsA("BasePart") and child ~= root and child.Transparency < 1 and #out < 16 then
				table.insert(out, { offset = root.CFrame:ToObjectSpace(child.CFrame), size = child.Size })
			end
		end
	end
	if #out == 0 then
		out = {
			{ offset = CFrame.identity, size = Vector3.new(2, 2, 1) },
			{ offset = CFrame.new(0, 1.6, 0), size = Vector3.new(1.2, 1.2, 1.2) },
			{ offset = CFrame.new(-1.5, 0, 0), size = Vector3.new(1, 2, 1) },
			{ offset = CFrame.new(1.5, 0, 0), size = Vector3.new(1, 2, 1) },
			{ offset = CFrame.new(-0.5, -2, 0), size = Vector3.new(1, 2, 1) },
			{ offset = CFrame.new(0.5, -2, 0), size = Vector3.new(1, 2, 1) },
		}
	end
	return out
end

local function rootHeight(caster: Model?): number
	local root = rootOf(caster)
	local character = caster
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if root and humanoid then
		return root.Size.Y / 2 + humanoid.HipHeight
	end
	return 3
end

local function shadowDash(def: PowerDef, caster: Model?, origin: Vector3, direction: Vector3)
	local length = direction.Magnitude
	local flat = flatOf(direction)
	local total = 0.6
	local holder = newHolder("ShadowDash", total + 1)
	local start = origin + Vector3.new(0, rootHeight(caster), 0)
	local stop = start + flat * length
	local base = CFrame.lookAt(start, start + flat)
	Sfx.play(def.impactSound, start, 1.2)
	-- Purple afterimages along the path (Phase Blade sheet): the body's pose, strongest at the end,
	-- each fading a moment after the one behind it.
	if length > 1 then
		local shape = ghostShape(caster)
		for index, frac in GHOST_FRACTIONS do
			local ghost = Instance.new("Model")
			ghost.Name = "Ghost"
			local at = base + flat * (length * frac)
			local opacity = 0.55 - 0.3 * frac
			local parts: { Part } = {}
			for _, g in shape do
				local p = newPart("Ghost", g.size, at * g.offset, if index % 2 == 0 then def.accent else def.color, opacity, Enum.Material.Neon)
				p.Parent = ghost
				table.insert(parts, p)
			end
			ghost.Parent = holder
			animate(ghost, 0.5, function(t)
				for _, p in parts do
					p.Transparency = opacity + (1 - opacity) * t
				end
			end, function()
				ghost:Destroy()
			end, (index - 1) * 0.035)
		end
	end
	-- The trail strip from start to stop.
	if length > 0.05 then
		local trail = makePiece(holder, def.kit, "TrailStrip", function()
			return trailModel(def.color)
		end)
		if trail then
			local tr: Piece = trail
			place(tr, base, Vector3.new(3, 3, length))
			animate(holder, 0.4, function(t)
				fade(tr, t)
			end)
		end
	end
	-- The slash ribbon at the end, blade height, sweeping across the front.
	local slash = makePiece(holder, def.kit, "SlashRibbon", function()
		return slashModel(def.color)
	end)
	if slash then
		local sl: Piece = slash
		place(sl, CFrame.lookAt(stop, stop + flat) * SLASH_FROM_CENTER)
		fade(sl, 1)
		animate(holder, 0.35, function(t)
			local time = t * 0.35
			fade(sl, if time < 0.06 then 1 - time / 0.06 else math.clamp((time - 0.1) / 0.25, 0, 1))
		end)
	end
	burst(holder, CFrame.new(stop), def.color, 16, NumberRange.new(4, 9), NumberRange.new(0.2, 0.4), 80, 0.35, SPARK_TEXTURE, 0)
	Sfx.play("Swing", stop, 1)
	animate(holder, total, function() end, function()
		holder:Destroy()
	end)
end

local function eruptPulse(holder: Instance, def: PowerDef, at: Vector3, index: number)
	if holder.Parent == nil then
		return
	end
	local k = math.clamp(index, 1, #ROCK_PIECES)
	local heightStuds = Powers.studs(ROCK_HEIGHT_METERS[k])
	Sfx.play(if index == 1 then def.impactSound else "DeckMove", at, 0.7)
	flash(holder, at + Vector3.new(0, 1.5, 0), def.color, 5, 14, 0.2)
	local ring = makeRing(holder, def.kit, "Ring", def.color, 0.25, 0.06, false)
	local crack = makePiece(holder, def.kit, "CrackCard", function()
		return cracksModel(def.accent, 6)
	end)
	local rocks = makePiece(holder, def.kit, ROCK_PIECES[k], function()
		return rocksModel(heightStuds, def.color)
	end)
	local yaw = CFrame.Angles(0, math.random() * 2 * math.pi, 0)
	burst(holder, CFrame.new(at + Vector3.new(0, 0.3, 0)), def.accent, 24, NumberRange.new(6, 14), NumberRange.new(0.5, 0.9), 35, 0.3, FIRE_TEXTURE, 3)
	animate(holder, 1.1, function(t)
		local time = t * 1.1
		local rise = easeOut(time / 0.15)
		local sink = math.clamp((time - 0.75) / 0.35, 0, 1)
		if rocks then
			place(rocks, CFrame.new(at) * yaw * CFrame.new(0, -heightStuds * (1 - rise + sink), 0))
			fade(rocks, sink)
		end
		ring.set(at, Powers.studs(def.pulseRadius or 1) * (0.75 + 0.25 * rise), math.clamp(time / 0.5, 0, 1))
		if crack then
			local r = Powers.studs(def.pulseRadius or 1) * 0.6
			place(crack, CFrame.new(at + Vector3.new(0, FLOOR_LIFT, 0)) * yaw, Vector3.new(r, 1, r))
			fade(crack, math.clamp((time - 0.2) / 0.8, 0, 1))
		end
	end)
end

-- The eruptions where the server puts them (Powers.pulseAlong, stopped short of a wall: `direction`
-- is as long as the line the server kept).
local function magmaEruption(def: PowerDef, origin: Vector3, direction: Vector3)
	local length = direction.Magnitude
	local flat = flatOf(direction)
	local pulses = math.max(1, def.pulses or 1)
	local radius = Powers.studs(def.pulseRadius or 1)
	local gap = def.pulseGap or 0
	local holder = newHolder("MagmaEruption", pulses * gap + 2.5)
	for k = 1, pulses do
		local along = Powers.pulseAlong(def, k)
		if along - radius * 0.5 > length then
			break
		end
		local centre = origin + flat * math.min(along, length)
		local at = clientFloor(centre) or centre
		if k == 1 then
			eruptPulse(holder, def, at, k)
		else
			task.delay((k - 1) * gap, eruptPulse, holder, def, at, k)
		end
	end
end

local function playImpact(def: PowerDef, caster: Model?, key: any, origin: Vector3, direction: Vector3, hits: { Model })
	stopWindup(key)
	if def.shape == "Dash" then
		shadowDash(def, caster, origin, direction)
	elseif def.shape == "Line" then
		magmaEruption(def, origin, direction)
	elseif def.id == "glacial_slam" then
		glacialSlam(def, origin, hits)
	else
		kineticPulse(def, origin)
	end
end

local function onPowerFx(powerId: any, stage: any, userId: any, origin: any, direction: any, hitModels: any, casterArg: any, impactAt: any)
	local def = Powers.get(powerId)
	if def == nil or typeof(userId) ~= "number" or typeof(origin) ~= "Vector3" or typeof(direction) ~= "Vector3" then
		return
	end
	local attacker = if userId ~= 0 then Players:GetPlayerByUserId(userId) else nil
	local caster: Model? = nil
	if typeof(casterArg) == "Instance" and casterArg:IsA("Model") then
		caster = casterArg
	elseif attacker then
		caster = attacker.Character
	end
	local key: any = caster or userId
	local casterIsMe = attacker == player
	if casterIsMe then
		pendingUntil = 0 -- the server answered
	end
	local hits: { Model } = {}
	if typeof(hitModels) == "table" then
		for _, model in hitModels do
			if typeof(model) == "Instance" and model:IsA("Model") then
				table.insert(hits, model)
			end
		end
	end
	local ok: boolean, err: any = true, nil
	if stage == "windup" then
		-- Seconds until the server resolves the impact (its windup, minus the trip here).
		local impactIn = def.windup
		if typeof(impactAt) == "number" and impactAt > 0 then
			impactIn = math.clamp(impactAt - workspace:GetServerTimeNow(), 0.05, def.windup)
		end
		if caster then
			PowerAnimPlayer.play(caster, def.id, impactIn)
		end
		if casterIsMe then
			PowerCinematics.windup(def, impactIn, false)
		end
		ok, err = pcall(playWindup, def, caster, key, origin, direction, impactIn)
	elseif stage == "impact" then
		ok, err = pcall(playImpact, def, caster, key, origin, direction, hits)
		PowerCinematics.impact(def, origin, casterIsMe, hits, true)
	elseif stage == "hit" then
		PowerCinematics.impact(def, origin, casterIsMe, hits, false)
	else
		return
	end
	if not ok then
		warn("[Blackline] power effect failed:", err)
	end
end

----------------------------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------------------------

function MeleeAbilityController.init()
	local existing = workspace:FindFirstChild("BlacklinePowerFx")
	if existing and existing:IsA("Folder") then
		fxFolder = existing
	else
		local folder = Instance.new("Folder")
		folder.Name = "BlacklinePowerFx"
		folder.Parent = workspace
		fxFolder = folder
	end
end

function MeleeAbilityController.start()
	Net.event("PowerFx").OnClientEvent:Connect(onPowerFx)
	RunService.RenderStepped:Connect(runAnims)
	local input = sibling("InputController")
	local signal = if input then input.PowerRequested else nil
	if typeof(signal) == "table" and typeof(signal.Connect) == "function" then
		signal:Connect(function()
			MeleeAbilityController.request()
		end)
	else
		warn("[Blackline] InputController.PowerRequested is missing; melee powers have no input yet")
	end
	-- A server answer that never comes (rejected request) frees the button again.
	player:GetAttributeChangedSignal("PowerReadyAt"):Connect(function()
		pendingUntil = 0
	end)
	-- The server called our windup off (death, melee put away, Core picked up): drop the warning,
	-- the clip and the camera move now.
	player:GetAttributeChangedSignal("PowerWindupUntil"):Connect(function()
		if numberAttr("PowerWindupUntil") <= workspace:GetServerTimeNow() then
			local character = player.Character
			stopWindup(character or player.UserId)
			stopWindup(player.UserId)
			if character and numberAttr("PowerActiveUntil") <= workspace:GetServerTimeNow() then
				PowerAnimPlayer.cancel(character)
				PowerCinematics.cancel()
			end
		end
	end)
end

return MeleeAbilityController
