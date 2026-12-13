--!strict
-- Client side of the BLACKLINE weapons: the four-slot quickbar, fire modes, prediction, instant
-- feedback. The client never decides hits, ammo or the equipped slot. It sends each trigger pull
-- with a sequence number; the server acks with authoritative state, so the ammo shown is
--     predicted = serverAmmo[slot] - (shots sent for that slot the server has not acked yet)
-- which stays correct when the server rejects a shot or a packet arrives late. The reserve only
-- changes on the server (reloads, respawns) and is shown as it arrives.
--
-- Quickbar (docs/blackline/EQUIPMENT_SPEC.md section 2): Primary, Secondary, Melee, Gadget (slot 4,
-- the server-reported Equipped_Gadget1). A key or tap switches at any moment: the hands change at
-- once and WeaponEquip(slot, seq) tells the server, which answers in WeaponState (equipAck = the
-- latest seq it handled). Until the answer to our latest request arrives, the server's slot is not
-- followed (rapid 1-2-1 spam can't yank the hands back); after it, a slot that differs means the
-- server refused or moved us, and the hands follow it. A switch cancels the old weapon's reload
-- (its magazine stays as it was) and drops the held trigger and aim (a spray or melee swing stops;
-- they count again once released). The only wait is Config.CombatCore.EquipDelay (per category)
-- before the new item can fire. Each weapon keeps its own fire-rate clock. Leaving the melee
-- during its power windup: the server keeps the melee in hand until the power resolves (cooldown
-- intact), so the new weapon waits for the windup too. With the gadget prepared, FIRE uses it
-- through GadgetController.use (the same server check as G); the server then hands the previous
-- weapon back.
-- Recoil sway: the horizontal kick follows a fixed per-weapon pattern (smooth noise along the shot
-- number of the current spray), so a spray drifts the same way every time.
--
-- Crouch (section 8): match only. The wanted state goes to the server (CrouchState), which sets
-- the character's "Crouching" attribute; CharacterRigController poses every crouched character
-- and lowers our own body, and the camera here adds the rest of Config.Movement.CrouchCameraDrop.
-- Walk speed multiplies by the character's "SlowFactor" attribute (StatusSystem) when present.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local CreatorConfig = require(Shared.CreatorConfig) -- [Creator] super speed limits (Speed.Min/Max/Default)
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local TeamUtil = require(Shared.Util.TeamUtil)
local Gadgets = require(Shared.Weapons.Gadgets)
local Registry = require(Shared.Weapons.Registry)
local Spread = require(Shared.Weapons.Spread)
local CameraController = require(script.Parent.CameraController)
local EffectsController = require(script.Parent.EffectsController)
local HudController = require(script.Parent.HudController)
local InputController = require(script.Parent.InputController)
local ViewmodelController = require(script.Parent.ViewmodelController)
local Sfx = require(script.Parent.Parent.Util.Sfx)
local EnvClient = require(script.Parent.Parent:WaitForChild("Environment"):WaitForChild("EnvClient")) :: any

local player = Players.LocalPlayer

type Slot = Registry.Slot
type HandSlot = Registry.HandSlot
type Def = Registry.Def

export type QuickbarEntry = {
	slot: string, -- "Primary" | "Secondary" | "Melee" | "Gadget"
	id: string?,
	name: string,
	ammo: number?, -- magazine (guns only)
	reserve: number?, -- rounds carried (guns only)
	active: boolean,
	cooldownLeft: number?, -- seconds (gadget, or the melee power)
	cooldownTotal: number?,
}

local WeaponController = {}

local defs: { [Slot]: Def } = {}
local serverAmmo: { [Slot]: number } = {}
local serverReserve: { [Slot]: number } = {}
local reloadEndsAt: { [Slot]: number } = {}
-- os.clock() of our own reload request per slot: the prediction is kept only while the server
-- may not have seen it yet (RELOAD_PREDICT_WINDOW), and is dropped when we switch away.
local reloadAskedAt: { [Slot]: number } = {}
local pending: { { seq: number, slot: Slot } } = {}
local sentSeq = 0
local ackSeq = 0

local equipped: HandSlot = "Primary"
local lastSlot: HandSlot = "Secondary"
local lastWeapon: Slot = "Primary" -- the weapon behind a prepared gadget
local equipSeq = 0 -- sequence of our latest WeaponEquip request
local equipAcked = 0 -- the latest request the server has answered (WeaponState.equipAck)
local requestedAt = 0 -- os.clock() of the last WeaponEquip request
local lastServerSlot: HandSlot? = nil -- the slot the latest WeaponState reported
local defsDirty = false -- the defs changed while a request was in flight: re-equip once it settles
local gadgetId: string? = nil -- slot 4, as the server reports it (WeaponState.gadget)
local equipReadyAt = 0
local powerHoldUntil = 0 -- os.clock(): the server keeps the melee in hand until its power windup ends
local leftMeleeAt = -math.huge -- os.clock() when the melee was last put away
local nextShotAt: { [Slot]: number } = {} -- per weapon, like the server's per-weapon fire bucket
local nextSwingAt = 0
local nextGadgetAt = 0
local triggerWasDown = false
-- A swap clears the held trigger and aim: they count again only after being released.
local fireLatch = false
local aimLatch = false
local alive = false
local humanoid: Humanoid? = nil
local rng = Random.new()
local lastAim = false
local shownReloadEnd = 0
local scopeGui: ScreenGui? = nil
-- Studio-only test overrides (BlacklineClientDev BindableFunction, see start()).
local devAim = false
local devFireUntil = 0
local viewmodelShown = false
local sprintMoved = false
local crouchBlend = 0
local crouchWanted = false -- predicted crouch (match only), also read by CharacterRigController
local crouchSent: boolean? = nil
local crouchSentAt = -math.huge
-- Horizontal recoil pattern: shot number within the current spray, per weapon.
local sprayIndex = 0
local sprayWeapon: string? = nil
local lastShotAt = -math.huge
local swaySeeds: { [string]: number } = {}

local GADGET_USE_GAP = 0.4 -- seconds between gadget uses from FIRE (the server has its own checks)
local CROUCH_SEND_GAP = 0.15 -- seconds between CrouchState sends (server: Config.CombatCore.CrouchMaxPerSecond)
local CROUCH_RETRY = 0.6 -- resend when the server's attribute still disagrees after this long
-- A request the server refused (or dropped as a flood) never gets the matching answer: after this
-- long the server's slot wins again, so the hands can't stay out of sync with the server.
local EQUIP_REQUEST_TIMEOUT = 1
-- How long our own reload prediction survives a WeaponState that doesn't show it yet.
local RELOAD_PREDICT_WINDOW = 0.6
-- Camera-space tracer start when the viewmodel is not posed (hidden), roughly where it would be.
local MUZZLE_FALLBACK = CFrame.new(0.4, -0.35, -1.6)

-- [Creator] Creator mode reads (docs/blackline/CREATOR_MODE.md 5.2). Every attribute here is written by
-- the server; the client only reads it for its own movement and to gate its own fire and aim.
local creatorBoosted = false -- the unarmed (HQ) branch below raised WalkSpeed: put it back once

-- Super speed multiplier: Creator_SpeedMul (clamped to Speed.Min..Max) while CreatorMode and
-- Creator_SuperSpeed are on, else 1.
local function creatorSpeedMul(): number
	if player:GetAttribute("CreatorMode") ~= true or player:GetAttribute("Creator_SuperSpeed") ~= true then
		return 1
	end
	local speed = CreatorConfig.Speed
	local value = player:GetAttribute("Creator_SpeedMul")
	if typeof(value) ~= "number" or value ~= value then
		value = speed.Default
	end
	return math.clamp(value :: number, speed.Min, speed.Max)
end

-- Hand combat replaces the gun: no gun fire and no ADS while it is on (HandCombatController owns LMB/RMB).
local function handsActive(): boolean
	return player:GetAttribute("CreatorMode") == true and player:GetAttribute("Creator_HandCombat") == true
end

-- Frozen (StatusSystem "Frozen"): no walking, no shots (the server refuses them too).
local function frozen(): boolean
	local character = player.Character
	local untilAt = if character then character:GetAttribute("FrozenUntil") else nil
	return typeof(untilAt) == "number" and untilAt > workspace:GetServerTimeNow()
end

-- Marksman scope: a clear circle in a black field (a huge UIStroke on a round frame), crosshair, dot.
local function buildScope()
	local gui = Instance.new("ScreenGui")
	gui.Name = "BlacklineScope"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 2
	gui.Enabled = false
	local lens = Instance.new("Frame")
	lens.Name = "Lens"
	lens.AnchorPoint = Vector2.new(0.5, 0.5)
	lens.Position = UDim2.fromScale(0.5, 0.5)
	lens.Size = UDim2.fromScale(0.78, 0.78)
	lens.BackgroundTransparency = 1
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.DominantAxis = Enum.DominantAxis.Height
	aspect.Parent = lens
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = lens
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2400
	stroke.Color = Color3.new(0, 0, 0)
	stroke.Parent = lens
	local ring = Instance.new("UIStroke")
	ring.Thickness = 3
	ring.Color = Color3.fromRGB(255, 122, 26)
	local inner = Instance.new("Frame")
	inner.Size = UDim2.fromScale(1, 1)
	inner.BackgroundTransparency = 1
	local innerCorner = Instance.new("UICorner")
	innerCorner.CornerRadius = UDim.new(0.5, 0)
	innerCorner.Parent = inner
	ring.Parent = inner
	inner.Parent = lens
	local function line(size: UDim2)
		local f = Instance.new("Frame")
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Position = UDim2.fromScale(0.5, 0.5)
		f.Size = size
		f.BorderSizePixel = 0
		f.BackgroundColor3 = Color3.fromRGB(20, 20, 22)
		f.Parent = lens
	end
	line(UDim2.new(1, 0, 0, 2))
	line(UDim2.new(0, 2, 1, 0))
	local dot = Instance.new("Frame")
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Position = UDim2.fromScale(0.5, 0.5)
	dot.Size = UDim2.fromOffset(6, 6)
	dot.BorderSizePixel = 0
	dot.BackgroundColor3 = Color3.fromRGB(255, 122, 26)
	local dotCorner = Instance.new("UICorner")
	dotCorner.CornerRadius = UDim.new(0.5, 0)
	dotCorner.Parent = dot
	dot.Parent = lens
	lens.Parent = gui
	gui.Parent = player:WaitForChild("PlayerGui")
	scopeGui = gui
end

for _, slot in Registry.SLOTS do
	local def = Registry.get(Registry.StarterLoadout[slot])
	if def then
		defs[slot] = def
		serverAmmo[slot] = def.magazine
		serverReserve[slot] = Registry.reserveOf(def)
		reloadEndsAt[slot] = 0
	end
end

-- The weapon slot in hand, or nil while the gadget is prepared.
local function weaponSlot(): Slot?
	if equipped == "Gadget" then
		return nil
	end
	return equipped :: Slot
end

local function current(): Def?
	local slot = weaponSlot()
	return if slot then defs[slot] else nil
end

local function gadgetHeld(): boolean
	return equipped == "Gadget" and gadgetId ~= nil
end

-- Deployed (FlowState InMatch; a Studio test that never set a FlowState counts too).
local function inMatch(): boolean
	local flow = player:GetAttribute("FlowState")
	return flow == "InMatch" or (flow == nil and RunService:IsStudio())
end

local function pendingFor(slot: Slot): number
	local count = 0
	for _, shot in pending do
		if shot.slot == slot then
			count += 1
		end
	end
	return count
end

local function predictedFor(slot: Slot): number
	return math.max(0, (serverAmmo[slot] or 0) - pendingFor(slot))
end

function WeaponController.predictedAmmo(): number
	local slot = weaponSlot()
	return if slot then predictedFor(slot) else 0
end

local function reloadProgress(): number?
	local slot = weaponSlot()
	local def = current()
	if slot == nil or def == nil then
		return nil
	end
	local ends = reloadEndsAt[slot] or 0
	local t = os.clock()
	if ends > t and def.reloadSeconds > 0 then
		return 1 - (ends - t) / def.reloadSeconds
	end
	return nil
end

local function isAiming(): boolean
	local def = current()
	-- [Creator] never with hand combat on (RMB is the hand shot then)
	return alive and def ~= nil and def.fireMode ~= "Melee" and not aimLatch and not handsActive() and (InputController.isAiming() or devAim)
end

local function refreshCamera()
	local def = current()
	if def == nil then
		CameraController.setAim(false, Config.Blaster.AimFov, 1, 0.2)
		return
	end
	-- [Creator] isAiming() is false while handsActive(), so ADS never zooms with hand combat on.
	CameraController.setRecover(def.recoil.recover)
	CameraController.setRecoilClimb(Registry.recoilClimb(def))
	CameraController.setAim(isAiming(), def.adsFov, def.adsSensitivity * Config.Blaster.AdsSensitivityScale, def.adsSeconds)
end

-- Equipping never fires or aims: the held trigger and aim count again only once released.
local function clearHeld()
	fireLatch = true
	aimLatch = true
	InputController.clearFireAim() -- fire and aim only; movement, sprint and crouch keep going
end

local function slotAvailable(slot: HandSlot): boolean
	if slot == "Gadget" then
		return gadgetId ~= nil and next(defs) ~= nil -- armed, with a gadget in Gadget1
	end
	return defs[slot :: Slot] ~= nil
end

-- Seconds before a newly drawn weapon can fire (Config.CombatCore.EquipDelay by category).
local function equipDelayOf(def: Def): number
	return Config.CombatCore.EquipDelay[def.category] or Config.CombatCore.EquipDelayDefault
end

-- Seconds left of our melee power's windup (server time), 0 when none is running.
local function powerWindupLeft(): number
	local untilAt = player:GetAttribute("PowerWindupUntil")
	if typeof(untilAt) ~= "number" or untilAt ~= untilAt then
		return 0
	end
	return math.clamp(untilAt - workspace:GetServerTimeNow(), 0, 5)
end

-- os.clock() when the server will have applied a switch away from the melee during its windup:
-- the windup, the server's PowerSwitchSlack, and a margin so our first shot arrives after it.
local function powerHoldEnd(windupLeft: number): number
	local core = Config.CombatCore
	return os.clock() + windupLeft + core.PowerSwitchSlack + core.PowerSwitchClientMargin
end

-- Leaving a slot: its reload is cancelled (the server does the same on switch; the magazine
-- stays as it was) and our reload prediction for it is dropped.
local function leaveSlot(nextSlot: HandSlot)
	if equipped == nextSlot then
		return
	end
	if equipped == "Melee" then
		-- The server holds the melee until its power resolves; the next item waits for that too.
		local hold = powerWindupLeft()
		if hold > 0 then
			powerHoldUntil = math.max(powerHoldUntil, powerHoldEnd(hold))
		end
		leftMeleeAt = os.clock()
	end
	lastSlot = equipped
	local from = weaponSlot()
	if from then
		reloadEndsAt[from] = 0
		reloadAskedAt[from] = 0
	end
	shownReloadEnd = 0
end

local function equipLocal(slot: HandSlot)
	local t = os.clock()
	if slot == "Gadget" then
		local id = gadgetId
		if id == nil then
			return
		end
		local from = weaponSlot()
		leaveSlot(slot)
		if from then
			lastWeapon = from
		end
		equipped = "Gadget"
		equipReadyAt = math.max(t + Gadgets.HeldEquipSeconds, powerHoldUntil)
		ViewmodelController.setGadget(id)
	else
		local weapon = slot :: Slot
		local def = defs[weapon]
		if def == nil then
			return
		end
		leaveSlot(slot)
		equipped = weapon
		lastWeapon = weapon
		equipReadyAt = math.max(t + equipDelayOf(def), powerHoldUntil)
		nextShotAt[weapon] = math.max(nextShotAt[weapon] or 0, equipReadyAt)
		ViewmodelController.setWeapon(def)
	end
	clearHeld()
	refreshCamera()
	Sfx.play("Equip")
end

-- choice: "Primary" | "Secondary" | "Melee" | "Gadget" | "Next" | "Previous" | "Last"
local function requestSlot(choice: string)
	if not alive or InputController.mode() ~= "Foot" then
		return
	end
	local order = Registry.HAND_SLOTS
	local slot: HandSlot? = nil
	if choice == "Next" or choice == "Previous" then
		local index = table.find(order, equipped) or 1
		local stepDir = if choice == "Next" then 1 else -1
		for i = 1, #order do
			local candidate = order[(index - 1 + stepDir * i) % #order + 1]
			if slotAvailable(candidate) then
				slot = candidate
				break
			end
		end
	elseif choice == "Last" then
		slot = lastSlot
	elseif Registry.isHandSlot(choice) then
		slot = choice :: HandSlot
	end
	if slot == nil or slot == equipped or not slotAvailable(slot) then
		return
	end
	-- No busy, reload or equip-timer lock: the switch shows at once and the server is told.
	equipSeq += 1
	requestedAt = os.clock()
	equipLocal(slot)
	Net.event("WeaponEquip"):FireServer(slot, equipSeq)
end

local function localParams(): RaycastParams
	local exclude: { Instance } = { EffectsController.folder() }
	local camera = workspace.CurrentCamera
	if camera then
		table.insert(exclude, camera)
	end
	if player.Character then
		table.insert(exclude, player.Character)
	end
	local myTeam = TeamUtil.teamOf(player)
	for _, other in Players:GetPlayers() do
		if other ~= player and other.Character and TeamUtil.teamOf(other) == myTeam then
			table.insert(exclude, other.Character)
		end
	end
	local botFolder = workspace:FindFirstChild("CrosswireBots")
	if botFolder then
		for _, bot in botFolder:GetChildren() do
			if bot:GetAttribute("CrosswireTeam") == myTeam then
				table.insert(exclude, bot)
			end
		end
	end
	local map = workspace:FindFirstChild("FloodlineStation")
	local cosmetic = if map then map:FindFirstChild("Cosmetic") else nil
	if cosmetic then
		table.insert(exclude, cosmetic)
	end
	local runtime = workspace:FindFirstChild("CrosswireRuntime")
	if runtime then
		table.insert(exclude, runtime)
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	params.IgnoreWater = true
	return params
end

local function castLocal(origin: Vector3, direction: Vector3, range: number, params: RaycastParams): RaycastResult?
	local result: RaycastResult? = nil
	for _ = 1, 4 do -- skip bodies of eliminated players, like the server does
		result = workspace:Raycast(origin, direction * range, params)
		if result == nil then
			break
		end
		local body = TeamUtil.resolveCharacter(result.Instance)
		local bodyHumanoid = if body then body:FindFirstChildOfClass("Humanoid") else nil
		if body and bodyHumanoid and bodyHumanoid.Health <= 0 then
			params:AddToFilter(body)
		else
			break
		end
	end
	return result
end

local function requestReload()
	local slot = weaponSlot()
	local def = current()
	if slot == nil or def == nil or def.fireMode == "Melee" or not alive then
		return
	end
	local t = os.clock()
	if (reloadEndsAt[slot] or 0) > t or predictedFor(slot) >= def.magazine or (serverReserve[slot] or 0) <= 0 then
		return
	end
	if t < powerHoldUntil then
		return -- the server still holds the melee (power windup): it would refuse the reload
	end
	reloadEndsAt[slot] = t + def.reloadSeconds -- predicted; WeaponState corrects it
	reloadAskedAt[slot] = t
	shownReloadEnd = reloadEndsAt[slot]
	ViewmodelController.reload(def.reloadSeconds)
	Net.event("WeaponReload"):FireServer(slot) -- the server refuses it for any other slot in hand
end

-- The equipped tracer (Tracer attribute, mirrored by DataService from the shop) colours your own
-- shots only (FLOW_SPEC shop catalog). The free default keeps the team colour.
local function ownTracerColor(): Color3?
	local id = player:GetAttribute("Tracer")
	if typeof(id) ~= "string" or id == "tracer_default" then
		return nil
	end
	local item = Progression.shopItem(id)
	return if item and item.kind == "Tracer" then item.color else nil
end

-- A fixed number per weapon id, so each weapon has its own sway pattern.
local function swaySeed(id: string): number
	local seed = swaySeeds[id]
	if seed == nil then
		local sum = 0
		for i = 1, #id do
			sum += string.byte(id, i) * i
		end
		seed = (sum % 97) + 0.31 -- off the integer lattice, where math.noise is always 0
		swaySeeds[id] = seed
	end
	return seed
end

-- Horizontal kick direction for the next shot, -1..1: smooth noise along the shot number of the
-- current spray, so every spray of a weapon drifts the same way (a pattern, not noise).
local function swayFor(def: Def): number
	local t = os.clock()
	-- A slow gun (pump, bolt) keeps its pattern across follow-up shots at its own cycle rate, instead
	-- of restarting every shot and always kicking the same way.
	local cycle = if def.rpm > 0 then 60 / def.rpm else 0
	local resetAfter = math.max(Config.CombatCore.RecoilPatternReset, cycle * Config.CombatCore.RecoilPatternCycles)
	if sprayWeapon ~= def.id or t - lastShotAt > resetAfter then
		sprayIndex = 0
		sprayWeapon = def.id
	end
	sprayIndex += 1
	lastShotAt = t
	local x = sprayIndex * Config.CombatCore.RecoilSwayStep + 0.5
	return math.clamp(math.noise(x, swaySeed(def.id)) * 2, -1, 1)
end

local function fire(def: Def, slot: Slot)
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	local viewport = camera.ViewportSize
	local ray = camera:ViewportPointToRay(viewport.X / 2, viewport.Y / 2)
	local origin = ray.Origin
	local center = ray.Direction.Unit
	local aiming = isAiming()
	local moving = if humanoid then math.min(1, humanoid.MoveDirection.Magnitude) else 0

	local sendDirection: Vector3
	local directions: { Vector3 }
	local seed = rng:NextInteger(0, 65535)
	if def.pellets > 1 then
		sendDirection = center
		directions = Spread.pellets(center, def.pellets, if aiming then def.spreadAds else def.spreadHip, seed)
	else
		local spread = (if aiming then def.spreadAds else def.spreadHip) + (if aiming then 0 else def.spreadMove * moving)
		sendDirection = Spread.cone(center, spread, rng)
		directions = { sendDirection }
	end

	local params = localParams()
	local myTeam = TeamUtil.teamOf(player)
	local claimedPart: BasePart? = nil
	local claimedPos: Vector3? = nil
	local hits: { Vector3 } = {}
	for _, dir in directions do
		local result = castLocal(origin, dir, def.range, params)
		table.insert(hits, if result then result.Position else origin + dir * def.range)
		if result and TeamUtil.resolveCharacter(result.Instance) == nil then
			EnvClient.impact(result.Instance, result.Position, result.Normal) -- per-material chips, dust, sparks, marks
		end
		if result and claimedPart == nil then
			local model, _, team = TeamUtil.resolveCharacter(result.Instance)
			if model and team and team ~= myTeam and result.Instance:IsA("BasePart") then
				claimedPart = result.Instance
				claimedPos = result.Position
			end
		end
	end

	sentSeq += 1
	table.insert(pending, { seq = sentSeq, slot = slot })
	-- The slot goes last: the server refuses the shot when it holds another weapon (no wrong magazine).
	Net.event("WeaponFire"):FireServer(sentSeq, origin, sendDirection, seed, aiming, claimedPart, claimedPos, slot)

	local color = TeamUtil.color(myTeam)
	local tracerColor = ownTracerColor() or color
	-- Visuals only: the tracer runs from the barrel tip in hand to the point the crosshair ray hit
	-- (the hit itself stays on the camera ray the server checks). With no viewmodel posed, a point
	-- low and right of the eye stands in (a tracer from the eye itself would be invisible end-on).
	local muzzle = ViewmodelController.muzzle() or camera.CFrame * MUZZLE_FALLBACK
	for _, hitPos in hits do
		-- Point blank (the hit is nearer than the barrel tip): no tracer drawn backwards.
		if (hitPos - muzzle.Position):Dot(center) > 0 then
			EffectsController.tracer(muzzle.Position, hitPos, tracerColor)
		end
		EffectsController.impact(hitPos, color)
	end
	EffectsController.muzzleFlash(muzzle, color)
	local factor = if aiming then def.recoil.adsFactor else 1
	CameraController.kick(def.recoil.pitch * factor, swayFor(def) * def.recoil.yaw * factor)
	ViewmodelController.fired(aiming)
	Sfx.play(def.sound)
end

local function tryFire(def: Def, slot: Slot, pressed: boolean)
	local me = player.Character
	if me and me:GetAttribute("Downed") then
		return -- downed (ReviveSystem): the server refuses shots, so don't draw them either
	end
	if me and me:GetAttribute("BellvineHeld") then
		return -- [Bellvine] held in the root cage: the server refuses shots and swings too
	end
	local t = os.clock()
	if t < equipReadyAt or (reloadEndsAt[slot] or 0) > t then
		return
	end
	if def.fireMode == "Melee" then
		local stats = def.melee
		if stats and t >= nextSwingAt then
			nextSwingAt = t + stats.swingSeconds
			ViewmodelController.swing(stats.swingSeconds)
			Sfx.play(def.sound)
			task.delay(stats.hitDelay, function()
				local camera = workspace.CurrentCamera
				if camera and alive and current() == def then
					Net.event("WeaponMelee"):FireServer(camera.CFrame.LookVector)
				end
			end)
		end
		return
	end
	if def.fireMode ~= "Auto" and not pressed then
		return -- semi and pump fire once per trigger press
	end
	local nextAt = nextShotAt[slot] or 0
	if t < nextAt then
		return
	end
	if predictedFor(slot) <= 0 then
		requestReload() -- does nothing with an empty reserve
		Sfx.play("Empty")
		nextShotAt[slot] = t + 0.35
		return
	end
	fire(def, slot)
	local interval = 60 / def.rpm
	nextShotAt[slot] = if t - nextAt > interval then t + interval else nextAt + interval
end

-- GadgetController requires nothing of ours today; required lazily so it never can form a cycle.
local gadgetController: any = nil
local function gadgets(): any
	if gadgetController == nil then
		gadgetController = require(script.Parent:WaitForChild("GadgetController")) :: any
	end
	return gadgetController
end

-- FIRE with slot 4 prepared: one use per press, through the normal gadget request.
local function useGadget(pressed: boolean)
	local id = gadgetId
	local t = os.clock()
	if not pressed or id == nil or t < equipReadyAt or t < nextGadgetAt then
		return
	end
	nextGadgetAt = t + GADGET_USE_GAP
	-- use() plays the empty click itself while the gadget cools down, and returns true once the
	-- request went to the server.
	if gadgets().use(id) == true then
		ViewmodelController.swing(0.45) -- a short toss / press
	end
end

-- Walk speed multiplier from a status (Slowed): StatusController.speedFactor() when that module
-- answers (required lazily), else the character's SlowFactor attribute while SlowedUntil runs.
local statusController: any = nil
local function slowFactor(): number
	if statusController == nil then
		local module = script.Parent:FindFirstChild("StatusController")
		local ok: boolean = false
		local result: any = nil
		if module and module:IsA("ModuleScript") then
			ok, result = pcall(require, module)
		end
		statusController = if ok and typeof(result) == "table" then result else false
	end
	local controller = statusController
	if controller and typeof(controller.speedFactor) == "function" then
		local ok, value = pcall(controller.speedFactor)
		if ok and typeof(value) == "number" and value == value then
			return math.clamp(value, 0, 1.5)
		end
	end
	local character = player.Character
	local value = if character then character:GetAttribute("SlowFactor") else nil
	local untilAt = if character then character:GetAttribute("SlowedUntil") else nil
	local running = typeof(untilAt) ~= "number" or untilAt > workspace:GetServerTimeNow()
	if running and typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return math.clamp(value, 0, 1.5)
	end
	return 1
end

-- Sends the wanted crouch to the server on change (throttled), and again if the server's
-- attribute still disagrees after a while.
local function syncCrouch()
	local character = player.Character
	if character == nil then
		return
	end
	local t = os.clock()
	if t - crouchSentAt < CROUCH_SEND_GAP then
		return
	end
	local confirmed = character:GetAttribute("Crouching") == true
	if crouchSent == nil and not crouchWanted and not confirmed then
		crouchSent = false -- nothing to tell the server
		return
	end
	if crouchSent ~= crouchWanted or (confirmed ~= crouchWanted and t - crouchSentAt > CROUCH_RETRY) then
		crouchSent = crouchWanted
		crouchSentAt = t
		Net.event("CrouchState"):FireServer(crouchWanted)
	end
end

local function step(dt: number)
	-- An equip request the server never answered (dropped as a flood): go back to the slot it
	-- last reported.
	if equipAcked < equipSeq and os.clock() - requestedAt > EQUIP_REQUEST_TIMEOUT then
		equipAcked = equipSeq
		local serverSlot = lastServerSlot
		if alive and serverSlot and serverSlot ~= equipped and slotAvailable(serverSlot) then
			equipLocal(serverSlot)
		end
	end
	local def = current()
	local slot = weaponSlot()
	local holdingGadget = gadgetHeld()
	local onFoot = InputController.mode() == "Foot"
	local rawFiring = onFoot and (InputController.isFiring() or os.clock() < devFireUntil)
	if fireLatch and not rawFiring then
		fireLatch = false
	end
	local firing = rawFiring and not fireLatch
	local pressed = firing and not triggerWasDown
	triggerWasDown = firing
	if aimLatch and not InputController.isAiming() then
		aimLatch = false
	end

	local h = humanoid
	local moving = if h then math.min(1, h.MoveDirection.Magnitude) else 0
	local grounded = h ~= nil and h.FloorMaterial ~= Enum.Material.Air
	local aiming = isAiming()
	if aiming ~= lastAim then
		lastAim = aiming
		refreshCamera()
	end
	-- Movement follows the weapon behind a prepared gadget.
	local moveDef = def or defs[lastWeapon]
	local deployed = inMatch()

	-- Sprint: held key or pad toggle, moving forward-ish, not aiming, firing or reloading. Match only.
	local reloading = slot ~= nil and (reloadEndsAt[slot] or 0) > os.clock()
	local sprinting = false
	if alive and h and moveDef and deployed and InputController.isSprintHeld() and moving > 0.1 and not aiming and not firing then
		local camera = workspace.CurrentCamera
		local forward = if camera then camera.CFrame.LookVector * Vector3.new(1, 0, 1) else Vector3.zero
		sprinting = forward.Magnitude > 0.01 and h.MoveDirection:Dot(forward.Unit) > 0.5 and not reloading
	end
	-- Toggled sprint (pad, touch) ends when the player fires, or stops after having run.
	if sprinting then
		sprintMoved = true
	elseif not InputController.isSprintHeld() then
		sprintMoved = false
	end
	if InputController.isSprintHeld() and (firing or (sprintMoved and moving < 0.1)) then
		InputController.endSprint()
		sprintMoved = false
	end
	-- Crouch (toggle), match only: slower, and the body and camera go down. Sprinting stands back up.
	if not deployed and onFoot and InputController.isCrouching() then
		InputController.setCrouch(false) -- crouch input does nothing outside a match
	end
	crouchWanted = alive and onFoot and deployed and InputController.isCrouching() and not sprinting
	syncCrouch()
	crouchBlend += ((if crouchWanted then 1 else 0) - crouchBlend) * (1 - math.exp(-dt * 14))
	if h then
		-- CharacterRigController lowers the body by CrouchHipDrop; the camera adds the rest.
		local extra = math.max(0, Config.Movement.CrouchCameraDrop - Config.CombatCore.CrouchHipDrop)
		local offset = Vector3.new(0, -extra * crouchBlend, 0)
		if (h.CameraOffset - offset).Magnitude > 0.005 then
			h.CameraOffset = offset
		end
	end
	if h and moveDef and alive then
		local speed = Config.Match.WalkSpeed * moveDef.moveSpeed
		if not onFoot then
			speed = 0 -- piloting the drone: the body stands still
		elseif sprinting then
			speed *= Config.Movement.SprintMultiplier
		else
			-- Aiming and crouching both slow you; together you get the slower of the two.
			local factor = 1
			if aiming then
				factor = math.min(factor, Config.Movement.AimMultiplier)
			end
			if crouchWanted then
				factor = math.min(factor, Config.Movement.CrouchMultiplier)
			end
			speed *= factor
		end
		speed *= slowFactor()
		speed *= creatorSpeedMul() -- [Creator] super speed
		if frozen() then
			speed = 0 -- [Creator] frozen: the server's 0 must not be overwritten here
		end
		creatorBoosted = false -- this branch owns WalkSpeed now
		if math.abs(h.WalkSpeed - speed) > 0.05 then
			h.WalkSpeed = speed
		end
	elseif h and alive and creatorSpeedMul() > 1 then
		-- [Creator] Unarmed (HQ, no weapon def): super speed still applies on foot.
		local speed = if frozen() or not onFoot then 0 else Config.Match.WalkSpeed * creatorSpeedMul()
		creatorBoosted = true
		if math.abs(h.WalkSpeed - speed) > 0.05 then
			h.WalkSpeed = speed
		end
	elseif h and alive and creatorBoosted then
		-- [Creator] Super speed went off while unarmed: back to the normal walk speed, once.
		creatorBoosted = false
		h.WalkSpeed = Config.Match.WalkSpeed
	end

	-- The server may have started a reload itself (empty magazine).
	local ends = if slot then reloadEndsAt[slot] or 0 else 0
	if def and ends > os.clock() and ends - shownReloadEnd > 0.25 then
		shownReloadEnd = ends
		ViewmodelController.reload(ends - os.clock())
	end

	-- The model in hand shows only on foot, alive, armed and in the first-person match camera
	-- (hidden while piloting the drone, and in HQ / menus where the camera is third person).
	-- [Creator] hand combat draws procedural fists even with no weapon def (contract 5.8).
	local show = alive and onFoot and (def ~= nil or holdingGadget or handsActive()) and CameraController.getMode() == "Match"
	if show ~= viewmodelShown then
		viewmodelShown = show
		ViewmodelController.setVisible(show)
	end
	ViewmodelController.step(dt, { aiming = aiming, sprinting = sprinting, moveSpeed = moving, grounded = grounded })
	local scope = scopeGui
	if scope then
		scope.Enabled = show and def ~= nil and def.scope == true and ViewmodelController.aimAmount() > 0.92
	end

	-- [Creator] Hand combat owns the trigger (HandCombatController); a frozen player can't fire.
	if alive and firing and not sprinting and not handsActive() and not frozen() then
		if def and slot then
			tryFire(def, slot, pressed)
		elseif holdingGadget then
			useGadget(pressed)
		end
	end
end

local function onState(payload: any)
	if typeof(payload) ~= "table" then
		return
	end
	local t = os.clock()
	local weapons = payload.weapons
	local changedDefs = false
	if payload.armed == false then
		-- Outside InMatch the server empties the hands (HQ, briefing, results): forget the old
		-- weapons so nothing fires, aims or shows a viewmodel until the next deployment arms us.
		table.clear(defs)
		table.clear(serverAmmo)
		table.clear(serverReserve)
		table.clear(reloadEndsAt)
		table.clear(reloadAskedAt)
		table.clear(nextShotAt)
	end
	local reported = payload.gadget
	local newGadget: string? = if payload.armed ~= false and typeof(reported) == "string" and Gadgets.get(reported) ~= nil
		then reported
		else nil
	local gadgetChanged = newGadget ~= gadgetId
	gadgetId = newGadget
	if typeof(payload.equipAck) == "number" and payload.equipAck == payload.equipAck then
		equipAcked = math.max(equipAcked, math.min(payload.equipAck, equipSeq))
	end
	-- A state sent before the server saw our latest switch: its reload timers are stale (A -> B -> A
	-- within a round trip would otherwise restart A's cancelled reload as a phantom).
	local switchUnanswered = equipAcked < equipSeq
	if typeof(weapons) == "table" then
		for _, slot in Registry.SLOTS do
			local entry = weapons[slot]
			if typeof(entry) == "table" and typeof(entry.id) == "string" then
				local def = Registry.get(entry.id)
				if def then
					if defs[slot] ~= def then
						defs[slot] = def
						changedDefs = true
					end
					if typeof(entry.ammo) == "number" then
						serverAmmo[slot] = entry.ammo
					end
					if typeof(entry.reserve) == "number" then
						serverReserve[slot] = entry.reserve
					end
					if typeof(entry.reload) == "number" and entry.reload == entry.reload then
						if slot ~= equipped then
							-- Put away: the server cancels its reload when it sees our switch (a
							-- report sent before that is stale), and the magazine stays as it was.
							reloadEndsAt[slot] = 0
						elseif entry.reload > 0 then
							if not switchUnanswered then
								reloadEndsAt[slot] = t + math.min(entry.reload, def.reloadSeconds)
							end
						elseif
							t - (reloadAskedAt[slot] or 0) > RELOAD_PREDICT_WINDOW
							or (serverAmmo[slot] or 0) >= def.magazine
							or (serverReserve[slot] or 0) <= 0
						then
							-- An older ack may still show no reload right after we predicted one;
							-- keep the prediction only while the server may not have seen it yet.
							reloadEndsAt[slot] = 0
						end
					end
				end
			end
		end
	end
	if typeof(payload.ack) == "number" then
		ackSeq = math.max(ackSeq, payload.ack)
		local kept = {}
		for _, shot in pending do
			if shot.seq > ackSeq then
				table.insert(kept, shot)
			end
		end
		pending = kept
	end
	local serverSlot = payload.equipped
	if Registry.isHandSlot(serverSlot) then
		lastServerSlot = serverSlot :: HandSlot
	end
	if equipAcked < equipSeq and t - requestedAt > EQUIP_REQUEST_TIMEOUT then
		equipAcked = equipSeq -- dropped: follow the server again
	end
	if changedDefs or (serverSlot == "Gadget" and gadgetChanged) then
		defsDirty = true
	end
	-- While our latest switch is unanswered, the server's slot is older than our hands: keep them.
	-- Once it is answered, a different slot means the server refused it or moved us (respawn,
	-- loadout change, gadget used), and the hands follow.
	if equipAcked >= equipSeq and Registry.isHandSlot(serverSlot) and slotAvailable(serverSlot :: HandSlot) then
		if serverSlot ~= equipped or defsDirty then
			defsDirty = false
			equipLocal(serverSlot :: HandSlot)
		end
	end
end

local function onCharacter(character: Model)
	local found = character:WaitForChild("Humanoid", 10)
	if not (found and found:IsA("Humanoid")) then
		return
	end
	local h: Humanoid = found
	humanoid = h
	alive = true
	table.clear(nextShotAt)
	table.clear(reloadAskedAt)
	nextSwingAt = 0
	nextGadgetAt = 0
	powerHoldUntil = 0
	sprayIndex = 0
	equipLocal("Primary")
	crouchBlend = 0
	crouchWanted = false
	crouchSent = nil
	h.Died:Connect(function()
		if humanoid == h then
			alive = false
			crouchWanted = false
			InputController.clear()
			refreshCamera()
		end
	end)
end

function WeaponController.equippedDef(): Def?
	return current()
end

-- The weapon slot in hand; while the gadget is prepared, the weapon it will hand back to.
-- (activeSlot() tells the gadget apart.)
function WeaponController.equippedSlot(): Slot
	return weaponSlot() or lastWeapon
end

-- "Primary" | "Secondary" | "Melee" | "Gadget"
function WeaponController.activeSlot(): string
	return equipped
end

-- The gadget in quickbar slot 4 (Equipped_Gadget1 as the server reports it), or nil.
function WeaponController.gadgetId(): string?
	return gadgetId
end

function WeaponController.isAlive(): boolean
	return alive
end

-- Predicted crouch of the local player (match only). CharacterRigController poses our own body
-- from this so it doesn't wait for the server's Crouching attribute.
function WeaponController.isCrouching(): boolean
	return crouchWanted
end

-- For the hotbar: the weapon in a slot, its (predicted) magazine and reload progress (0..1 or nil).
function WeaponController.slotInfo(slot: Slot): (Def?, number, number?)
	local def = defs[slot]
	if def == nil then
		return nil, 0, nil
	end
	if slot == equipped then
		return def, predictedFor(slot), reloadProgress()
	end
	return def, serverAmmo[slot] or 0, nil
end

-- Rounds carried for a weapon slot (0 when empty or melee).
function WeaponController.reserveOf(slot: Slot): number
	return serverReserve[slot] or 0
end

-- MeleeAbilityController (another module, required lazily): its state() gives the power cooldown.
local meleeAbility: any = nil
local function powerCooldown(): (number?, number?)
	if meleeAbility == nil then
		local module = script.Parent:FindFirstChild("MeleeAbilityController")
		if module and module:IsA("ModuleScript") then
			local ok, result = pcall(require, module)
			if ok and typeof(result) == "table" then
				meleeAbility = result
			end
		end
	end
	local controller = meleeAbility
	if controller and typeof(controller.state) == "function" then
		local ok, state = pcall(controller.state)
		if ok and typeof(state) == "table" and typeof(state.cooldownLeft) == "number" then
			local total = if typeof(state.cooldownTotal) == "number" then state.cooldownTotal else nil
			return state.cooldownLeft, total
		end
	end
	-- Fallback: the server's PowerReadyAt attribute (total unknown).
	local readyAt = player:GetAttribute("PowerReadyAt")
	if typeof(readyAt) == "number" then
		return math.max(0, readyAt - workspace:GetServerTimeNow()), nil
	end
	return nil, nil
end

-- The four quickbar entries in slot order (EQUIPMENT_SPEC.md section 2 contract).
function WeaponController.quickbar(): { QuickbarEntry }
	local out: { QuickbarEntry } = {}
	for _, slot in Registry.HAND_SLOTS do
		if slot == "Gadget" then
			local id = if next(defs) ~= nil then gadgetId else nil
			local gadget = if id then Gadgets.get(id) else nil
			local left: number? = nil
			local total: number? = nil
			if gadget then
				total = gadget.cooldown
				local readyAt = player:GetAttribute(Gadgets.readyAttribute(gadget.id))
				left = if typeof(readyAt) == "number" then math.max(0, readyAt - workspace:GetServerTimeNow()) else 0
			end
			table.insert(out, {
				slot = slot,
				id = id,
				name = if gadget then gadget.displayName else "",
				ammo = nil,
				reserve = nil,
				active = equipped == "Gadget",
				cooldownLeft = left,
				cooldownTotal = total,
			})
		else
			local weapon = slot :: Slot
			local def = defs[weapon]
			local ammo: number? = nil
			local reserve: number? = nil
			local left: number? = nil
			local total: number? = nil
			if def and def.fireMode ~= "Melee" then
				ammo = predictedFor(weapon)
				reserve = serverReserve[weapon] or 0
			elseif def and def.power then
				left, total = powerCooldown()
			end
			table.insert(out, {
				slot = slot,
				id = if def then def.id else nil,
				name = if def then def.displayName else "",
				ammo = ammo,
				reserve = reserve,
				active = equipped == weapon,
				cooldownLeft = left,
				cooldownTotal = total,
			})
		end
	end
	return out
end

-- True when a reload would do something (a gun, not full, rounds in reserve, not reloading).
function WeaponController.canReload(): boolean
	local slot = weaponSlot()
	local def = current()
	return alive
		and slot ~= nil
		and def ~= nil
		and def.fireMode ~= "Melee"
		and (reloadEndsAt[slot] or 0) <= os.clock()
		and predictedFor(slot) < def.magazine
		and (serverReserve[slot] or 0) > 0
end

function WeaponController.reloadProgress(): number?
	return reloadProgress()
end

function WeaponController.init()
	HudController.setAmmoSource(function()
		local def = current()
		if def == nil or def.fireMode == "Melee" then
			return 0, 0, nil
		end
		return WeaponController.predictedAmmo(), def.magazine, reloadProgress()
	end)
	HudController.setWeaponSource(function()
		local def = current()
		if def then
			return def.displayName
		end
		local gadget = if gadgetHeld() and gadgetId then Gadgets.get(gadgetId) else nil
		return if gadget then gadget.displayName else ""
	end)
end

-- Studio-only: lets the MCP command bar drive the weapon to test the rig without a keyboard.
--   ClientDev:Invoke("slot", "Secondary" | "Gadget") / ("reload") / ("inspect") / ("aim", true)
--   / ("fire", seconds) / ("crouch", true) / ("state")
local function buildDevHook()
	if not RunService:IsStudio() then
		return
	end
	local hook = Instance.new("BindableFunction")
	hook.Name = "BlacklineClientDev"
	hook.OnInvoke = function(command: string, arg: any): any
		if command == "slot" then
			requestSlot(tostring(arg))
		elseif command == "reload" then
			requestReload()
		elseif command == "inspect" then
			ViewmodelController.inspect()
		elseif command == "aim" then
			devAim = arg == true
		elseif command == "fire" then
			devFireUntil = os.clock() + (if typeof(arg) == "number" then arg else 0.1)
		elseif command == "crouch" then
			InputController.setCrouch(arg == true)
		end
		local def = current()
		local slot = weaponSlot()
		return string.format(
			"equipped=%s weapon=%s ammo=%d/%d gadget=%s crouch=%s aim=%.2f",
			equipped,
			if def then def.id else "?",
			WeaponController.predictedAmmo(),
			if slot then serverReserve[slot] or 0 else 0,
			tostring(gadgetId),
			tostring(crouchWanted),
			ViewmodelController.aimAmount()
		)
	end
	hook.Parent = player:WaitForChild("PlayerScripts")
end

function WeaponController.start()
	task.spawn(buildScope)
	task.spawn(buildDevHook)
	Net.event("WeaponState").OnClientEvent:Connect(onState)
	InputController.ReloadRequested:Connect(requestReload)
	InputController.SlotRequested:Connect(requestSlot)
	InputController.InspectRequested:Connect(function()
		if alive and current() ~= nil then
			ViewmodelController.inspect()
		end
	end)
	-- A power the server accepted just before it saw our switch away from the melee: the server
	-- keeps the melee in hand until the windup ends, so the item we drew waits for it as well.
	player:GetAttributeChangedSignal("PowerWindupUntil"):Connect(function()
		-- (Melee -> 1 -> 2 within a round trip still counts: the server's deferred switch takes the latest.)
		local hold = powerWindupLeft()
		if hold > 0 and equipped ~= "Melee" and os.clock() - leftMeleeAt < 1 then
			powerHoldUntil = math.max(powerHoldUntil, powerHoldEnd(hold))
			equipReadyAt = math.max(equipReadyAt, powerHoldUntil)
			local slot = weaponSlot()
			if slot then
				nextShotAt[slot] = math.max(nextShotAt[slot] or 0, equipReadyAt)
			end
		end
	end)
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
	RunService:BindToRenderStep("BlacklineWeapon", Enum.RenderPriority.Camera.Value + 2, step)
end

return WeaponController
