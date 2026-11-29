--!strict
-- Client side of the BLACKLINE weapons: slots, fire modes, prediction, instant feedback.
-- The client never decides hits, ammo or the equipped weapon. It sends each trigger pull with a
-- sequence number; the server acks with authoritative state, so the ammo shown is
--     predicted = serverAmmo[slot] - (shots sent for that slot the server has not acked yet)
-- which stays correct when the server rejects a shot or a packet arrives late.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local TeamUtil = require(Shared.Util.TeamUtil)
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
type Def = Registry.Def

local WeaponController = {}

local defs: { [Slot]: Def } = {}
local serverAmmo: { [Slot]: number } = {}
local reloadEndsAt: { [Slot]: number } = {}
local pending: { { seq: number, slot: Slot } } = {}
local sentSeq = 0
local ackSeq = 0

local equipped: Slot = "Primary"
local lastSlot: Slot = "Secondary"
local requestedSlot: Slot? = nil
local equipReadyAt = 0
local nextShotAt = 0
local nextSwingAt = 0
local triggerWasDown = false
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
		reloadEndsAt[slot] = 0
	end
end

local function current(): Def?
	return defs[equipped]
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

function WeaponController.predictedAmmo(): number
	return math.max(0, (serverAmmo[equipped] or 0) - pendingFor(equipped))
end

local function reloadProgress(): number?
	local def = current()
	local ends = reloadEndsAt[equipped] or 0
	local t = os.clock()
	if def and ends > t and def.reloadSeconds > 0 then
		return 1 - (ends - t) / def.reloadSeconds
	end
	return nil
end

local function isAiming(): boolean
	local def = current()
	return alive and def ~= nil and def.fireMode ~= "Melee" and (InputController.isAiming() or devAim)
end

local function refreshCamera()
	local def = current()
	if def == nil then
		return
	end
	CameraController.setRecover(def.recoil.recover)
	CameraController.setAim(isAiming(), def.adsFov, def.adsSensitivity, def.adsSeconds)
end

local function equipLocal(slot: Slot)
	local def = defs[slot]
	if def == nil then
		return
	end
	if equipped ~= slot then
		lastSlot = equipped
		reloadEndsAt[equipped] = 0 -- the server cancels a reload on switch
	end
	equipped = slot
	equipReadyAt = os.clock() + def.equipSeconds
	nextShotAt = math.max(nextShotAt, equipReadyAt)
	ViewmodelController.setWeapon(def)
	refreshCamera()
	Sfx.play("Equip")
end

local function requestSlot(choice: string)
	if not alive then
		return
	end
	local order = Registry.SLOTS
	local slot: Slot? = nil
	if choice == "Next" or choice == "Previous" then
		local index = table.find(order, equipped) or 1
		local stepDir = if choice == "Next" then 1 else -1
		for i = 1, #order do
			local candidate = order[(index - 1 + stepDir * i) % #order + 1]
			if defs[candidate] then
				slot = candidate
				break
			end
		end
	elseif choice == "Last" then
		slot = lastSlot
	elseif Registry.isSlot(choice) then
		slot = choice :: Slot
	end
	if slot == nil or slot == equipped or defs[slot] == nil then
		return
	end
	requestedSlot = slot
	equipLocal(slot)
	Net.event("WeaponEquip"):FireServer(slot)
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
	local def = current()
	if def == nil or def.fireMode == "Melee" or not alive then
		return
	end
	local t = os.clock()
	if (reloadEndsAt[equipped] or 0) > t or WeaponController.predictedAmmo() >= def.magazine then
		return
	end
	reloadEndsAt[equipped] = t + def.reloadSeconds -- predicted; WeaponState corrects it
	shownReloadEnd = reloadEndsAt[equipped]
	ViewmodelController.reload(def.reloadSeconds)
	Net.event("WeaponReload"):FireServer()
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

local function fire(def: Def)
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
	table.insert(pending, { seq = sentSeq, slot = equipped })
	Net.event("WeaponFire"):FireServer(sentSeq, origin, sendDirection, seed, aiming, claimedPart, claimedPos)

	local color = TeamUtil.color(myTeam)
	local tracerColor = ownTracerColor() or color
	local muzzle = ViewmodelController.muzzle() or CFrame.new(origin)
	for _, hitPos in hits do
		EffectsController.tracer(muzzle.Position, hitPos, tracerColor)
		EffectsController.impact(hitPos, color)
	end
	EffectsController.muzzleFlash(muzzle, color)
	local factor = if aiming then def.recoil.adsFactor else 1
	CameraController.kick(def.recoil.pitch * factor, (rng:NextNumber() * 2 - 1) * def.recoil.yaw * factor)
	ViewmodelController.fired(aiming)
	Sfx.play(def.sound)
end

local function tryFire(def: Def, pressed: boolean)
	local t = os.clock()
	if t < equipReadyAt or (reloadEndsAt[equipped] or 0) > t then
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
				if camera and alive and defs[equipped] == def then
					Net.event("WeaponMelee"):FireServer(camera.CFrame.LookVector)
				end
			end)
		end
		return
	end
	if def.fireMode ~= "Auto" and not pressed then
		return -- semi and pump fire once per trigger press
	end
	if t < nextShotAt then
		return
	end
	if WeaponController.predictedAmmo() <= 0 then
		requestReload()
		Sfx.play("Empty")
		nextShotAt = t + 0.35
		return
	end
	fire(def)
	local interval = 60 / def.rpm
	nextShotAt = if t - nextShotAt > interval then t + interval else nextShotAt + interval
end

local function step(dt: number)
	local def = current()
	local onFoot = InputController.mode() == "Foot"
	local firing = onFoot and (InputController.isFiring() or os.clock() < devFireUntil)
	local pressed = firing and not triggerWasDown
	triggerWasDown = firing

	local h = humanoid
	local moving = if h then math.min(1, h.MoveDirection.Magnitude) else 0
	local grounded = h ~= nil and h.FloorMaterial ~= Enum.Material.Air
	local aiming = isAiming()
	if aiming ~= lastAim then
		lastAim = aiming
		refreshCamera()
	end

	-- Sprint: held key or pad toggle, moving forward-ish, not aiming, firing or reloading.
	local sprinting = false
	if alive and h and def and InputController.isSprintHeld() and moving > 0.1 and not aiming and not firing then
		local camera = workspace.CurrentCamera
		local forward = if camera then camera.CFrame.LookVector * Vector3.new(1, 0, 1) else Vector3.zero
		sprinting = forward.Magnitude > 0.01 and h.MoveDirection:Dot(forward.Unit) > 0.5 and (reloadEndsAt[equipped] or 0) <= os.clock()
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
	-- Crouch (toggle): slower and a lower camera. Sprinting stands back up.
	local crouching = alive and onFoot and InputController.isCrouching() and not sprinting
	crouchBlend += ((if crouching then 1 else 0) - crouchBlend) * (1 - math.exp(-dt * 14))
	if h then
		local offset = Vector3.new(0, -Config.Movement.CrouchCameraDrop * crouchBlend, 0)
		if (h.CameraOffset - offset).Magnitude > 0.005 then
			h.CameraOffset = offset
		end
	end
	if h and def and alive then
		local speed = Config.Match.WalkSpeed * def.moveSpeed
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
			if crouching then
				factor = math.min(factor, Config.Movement.CrouchMultiplier)
			end
			speed *= factor
		end
		if math.abs(h.WalkSpeed - speed) > 0.05 then
			h.WalkSpeed = speed
		end
	end

	-- The server may have started a reload itself (empty magazine).
	local ends = reloadEndsAt[equipped] or 0
	if def and ends > os.clock() and ends - shownReloadEnd > 0.25 then
		shownReloadEnd = ends
		ViewmodelController.reload(ends - os.clock())
	end

	-- The weapon model shows only on foot, alive, armed and in the first-person match camera
	-- (hidden while piloting the drone, and in HQ / menus where the camera is third person).
	local show = alive and onFoot and def ~= nil and CameraController.getMode() == "Match"
	if show ~= viewmodelShown then
		viewmodelShown = show
		ViewmodelController.setVisible(show)
	end
	ViewmodelController.step(dt, { aiming = aiming, sprinting = sprinting, moveSpeed = moving, grounded = grounded })
	local scope = scopeGui
	if scope then
		scope.Enabled = show and def ~= nil and def.scope == true and ViewmodelController.aimAmount() > 0.92
	end

	if alive and def and firing and not sprinting then
		tryFire(def, pressed)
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
		table.clear(reloadEndsAt)
		requestedSlot = nil
	end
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
					if typeof(entry.reload) == "number" then
						if entry.reload > 0 then
							reloadEndsAt[slot] = t + entry.reload
						elseif (serverAmmo[slot] or 0) >= def.magazine or slot ~= equipped then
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
	if Registry.isSlot(serverSlot) then
		if requestedSlot ~= nil then
			if serverSlot == requestedSlot then
				requestedSlot = nil
			end
		elseif serverSlot ~= equipped or changedDefs then
			equipLocal(serverSlot :: Slot) -- the server moved us (respawn, loadout change)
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
	nextShotAt = 0
	nextSwingAt = 0
	requestedSlot = nil
	equipLocal("Primary")
	crouchBlend = 0
	h.Died:Connect(function()
		if humanoid == h then
			alive = false
			InputController.clear()
			refreshCamera()
		end
	end)
end

function WeaponController.equippedDef(): Def?
	return current()
end

function WeaponController.equippedSlot(): Slot
	return equipped
end

function WeaponController.isAlive(): boolean
	return alive
end

-- For the hotbar: the weapon in a slot, its (predicted) magazine and reload progress (0..1 or nil).
function WeaponController.slotInfo(slot: Slot): (Def?, number, number?)
	local def = defs[slot]
	if def == nil then
		return nil, 0, nil
	end
	if slot == equipped then
		return def, WeaponController.predictedAmmo(), reloadProgress()
	end
	return def, serverAmmo[slot] or 0, nil
end

-- True when a reload would do something (a gun, not full, not already reloading).
function WeaponController.canReload(): boolean
	local def = current()
	return alive
		and def ~= nil
		and def.fireMode ~= "Melee"
		and (reloadEndsAt[equipped] or 0) <= os.clock()
		and WeaponController.predictedAmmo() < def.magazine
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
		return if def then def.displayName else ""
	end)
end

-- Studio-only: lets the MCP command bar drive the weapon to test the rig without a keyboard.
--   ClientDev:Invoke("slot", "Secondary") / ("reload") / ("inspect") / ("aim", true) / ("fire", seconds) / ("state")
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
		end
		local def = current()
		return string.format("equipped=%s weapon=%s ammo=%d aim=%.2f", equipped, if def then def.id else "?", WeaponController.predictedAmmo(), ViewmodelController.aimAmount())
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
		if alive then
			ViewmodelController.inspect()
		end
	end)
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
	RunService:BindToRenderStep("BlacklineWeapon", Enum.RenderPriority.Camera.Value + 2, step)
end

return WeaponController
