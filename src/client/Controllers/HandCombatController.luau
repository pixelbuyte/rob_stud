--!strict
-- [Creator] Hand combat, client side (docs/blackline/CREATOR_MODE.md 4.6, owner decision D16).
--
-- Active while CreatorClient.isOn("HandCombat"), the character is alive and the view is Match or HQ:
-- ViewmodelController.setHandsMode(true) puts the weapon away and shows two fists; leaving restores it.
--   PUNCH      LMB, pad R2 or the CreatorHud PUNCH button: jab, jab, cross, uppercut
--              (CreatorConfig.HandCombat.Combo). The client keeps the combo index and window, plays
--              ViewmodelController.punch with a CameraController kick at once, and sends
--              CreatorAction Punch(look, index). Holding keeps punching; a press during a punch is
--              buffered until it ends. The server picks the target and owns the damage.
--   HAND SHOT  RMB, F or the HUD HAND SHOT button: glowing kinetic rounds at Shot.PerSecond while
--              held. Plays ViewmodelController.handShot and sends CreatorAction HandShot(palm, look).
--              CreatorFx draws every round from the server's broadcast. This client may also draw its
--              own round at once: CreatorFx asks claimEcho(origin, dir) before drawing a HandShot and
--              skips the echo of a round drawn here. Predicted rounds only start once CreatorFx has
--              asked at least once, so a round is never drawn twice.
-- Keys go through ContextActionService at High + Fly.ActionPriorityOffset, bound only while active,
-- and call CreatorClient.press, so keys and HUD buttons share one handler per ability. The weapon's
-- own fire and ADS are gated in WeaponController (CREATOR_MODE.md 5.2, A1); F's inspect is a no-op
-- in hands mode (ViewmodelController). Nothing here is trusted by the server.

local ContextActionService = game:GetService("ContextActionService")
local Debris = game:GetService("Debris")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local Client = script.Parent.Parent
local CreatorClient = require(Client.UI.CreatorClient)
local Sfx = require(Client.Util.Sfx)
local CameraController = require(script.Parent.CameraController)
local FlowController = require(script.Parent.FlowController)
local InputController = require(script.Parent.InputController)
local ViewmodelController = require(script.Parent.ViewmodelController)

type HandSide = ViewmodelController.HandSide
type PunchKind = ViewmodelController.PunchKind
type Tracer = { part: Part, origin: Vector3, dir: Vector3, total: number, front: number }
type Pending = { at: number, dir: Vector3 }

local HandCombatController = {}

local player = Players.LocalPlayer

local HC = CreatorConfig.HandCombat
local COMBO = HC.Combo
local SHOT = HC.Shot
local KICKS: { [string]: number } = HC.CameraKick :: any
local SHOT_INTERVAL = 1 / SHOT.PerSecond
local PRIORITY = Enum.ContextActionPriority.High.Value + CreatorConfig.Fly.ActionPriorityOffset
local ACTION_PUNCH = "CreatorHandPunch"
local ACTION_SHOT = "CreatorHandShot"
-- Presentation and network-slack constants (not gameplay tuning):
local WINDOW_MARGIN = 0.1 -- seconds: the client closes a combo this much before the server window (jitter)
local STATE_CHECK_SECONDS = 0.1 -- how often an active controller re-checks active()
local ECHO_WINDOW_SECONDS = 0.6 -- how long a predicted round waits for its server echo
local ECHO_DOT = math.cos(math.rad(3)) -- an echo's direction must be within this of the predicted round
local TRACER_LENGTH = 5 -- studs of glowing streak
local TRACER_WIDTH = 0.12
local PUNCH_VOLUME = 0.55 -- for a Creator Store sound (Assets.PunchSound); 0 plays Sfx "Swing"
local SHOT_VOLUME = 0.4 -- for Assets.HandShotSound; 0 plays Sfx "Fire"

local activeNow = false
local punchHeld = false
local punchQueued = false
local shotHeld = false
local shotQueued = false
local lastIndex = 0
local lastPunchAt = -math.huge
local busyUntil = 0
local nextShotAt = 0
local checkClock = 0
local loop: RBXScriptConnection? = nil
local diedConnection: RBXScriptConnection? = nil
local sunk: { [EnumItem]: boolean } = {} -- inputs whose Begin this controller sank

local tracers: { Tracer } = {}
local pool: { Part } = {}
local folder: Folder? = nil
local pending: { Pending } = {}
local echoFilterUsed = false
local aimParams = RaycastParams.new()
aimParams.FilterType = Enum.RaycastFilterType.Exclude
aimParams.IgnoreWater = true

-- State -------------------------------------------------------------------------------------------

local function livingCharacter(): Model?
	local character = player.Character
	if character == nil or character.Parent == nil then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return nil
	end
	return character
end

-- Hand combat is on, the character is alive and the view is the match or the HQ.
function HandCombatController.active(): boolean
	if not CreatorClient.isOn("HandCombat") then
		return false
	end
	local view = FlowController.view()
	if view ~= "Match" and view ~= "HQ" then
		return false
	end
	return livingCharacter() ~= nil
end

-- Active and able to strike right now (on foot, not downed, held, riding or frozen). The server
-- checks the same states again.
local function canAct(): boolean
	if not activeNow or InputController.mode() ~= "Foot" then
		return false
	end
	local character = livingCharacter()
	if character == nil then
		return false
	end
	if character:GetAttribute("Downed") or character:GetAttribute("BellvineHeld") or character:GetAttribute("DragonRider") then
		return false
	end
	local frozenUntil = character:GetAttribute("FrozenUntil")
	return not (typeof(frozenUntil) == "number" and frozenUntil > workspace:GetServerTimeNow())
end

local function releaseAll()
	punchHeld = false
	punchQueued = false
	shotHeld = false
	shotQueued = false
	table.clear(sunk)
end

-- A Creator Store sound when CreatorConfig.Assets has one, else the shipped placeholder.
local function playSound(assetId: number, fallback: string, volume: number)
	if assetId ~= 0 then
		local sound = Instance.new("Sound")
		sound.SoundId = "rbxassetid://" .. tostring(assetId)
		sound.Volume = volume
		sound.Parent = SoundService
		sound:Play()
		Debris:AddItem(sound, 3)
	else
		Sfx.play(fallback)
	end
end

-- Predicted rounds --------------------------------------------------------------------------------

local function tracerFolder(): Folder
	local current = folder
	if current and current.Parent then
		return current
	end
	local made = Instance.new("Folder")
	made.Name = "CreatorHandsClient" -- client-only, never seen by the server
	made.Parent = workspace
	folder = made
	table.clear(pool) -- pooled parts went with the old folder
	return made
end

local function takePart(): Part
	local parent = tracerFolder()
	local part = table.remove(pool)
	if part and part.Parent == parent then
		return part
	end
	local made = Instance.new("Part")
	made.Name = "HandRound"
	made.Anchored = true
	made.CanCollide = false
	made.CanQuery = false
	made.CanTouch = false
	made.CastShadow = false
	made.Material = Enum.Material.Neon
	made.Color = HC.KnuckleGlow
	made.Transparency = 1
	made.Size = Vector3.new(TRACER_WIDTH, TRACER_WIDTH, TRACER_LENGTH)
	made.Parent = parent
	return made
end

local function releasePart(part: Part)
	part.Transparency = 1
	if #pool < SHOT.MaxLivePerPlayer then
		table.insert(pool, part)
	else
		part:Destroy()
	end
end

local function clearTracers()
	for _, tracer in tracers do
		releasePart(tracer.part)
	end
	table.clear(tracers)
	table.clear(pending)
end

-- What the crosshair looks at, up to the round's range (own body, viewmodel and effects excluded).
local function aimPoint(camCF: CFrame): Vector3
	local exclude: { Instance } = {}
	local character = player.Character
	if character then
		table.insert(exclude, character)
	end
	local camera = workspace.CurrentCamera
	if camera then
		table.insert(exclude, camera)
	end
	local own = folder
	if own then
		table.insert(exclude, own)
	end
	local fx = workspace:FindFirstChild("CreatorFxClient")
	if fx then
		table.insert(exclude, fx)
	end
	aimParams.FilterDescendantsInstances = exclude
	local reach = camCF.LookVector * SHOT.MaxRangeStuds
	local result = workspace:Raycast(camCF.Position, reach, aimParams)
	return if result then result.Position else camCF.Position + reach
end

-- Draws this client's round at once (from the palm to what the crosshair is on) and remembers it, so
-- CreatorFx can skip the server's echo of it.
local function predictRound(origin: Vector3, camCF: CFrame)
	if not echoFilterUsed or #tracers >= SHOT.MaxLivePerPlayer then
		return
	end
	local offset = aimPoint(camCF) - origin
	local total = offset.Magnitude
	if total < 0.5 then
		return
	end
	table.insert(tracers, { part = takePart(), origin = origin, dir = offset / total, total = total, front = 0 })
	table.insert(pending, { at = os.clock(), dir = camCF.LookVector })
	while #pending > SHOT.MaxLivePerPlayer do
		table.remove(pending, 1)
	end
end

local function stepTracers(dt: number)
	for index = #tracers, 1, -1 do
		local tracer = tracers[index]
		tracer.front += SHOT.SpeedStudsPerSecond * dt
		local tail = math.max(0, tracer.front - TRACER_LENGTH)
		if tail >= tracer.total then
			releasePart(tracer.part)
			table.remove(tracers, index)
		else
			local front = math.min(tracer.front, tracer.total)
			local centre = tracer.origin + tracer.dir * ((front + tail) * 0.5)
			tracer.part.Size = Vector3.new(TRACER_WIDTH, TRACER_WIDTH, math.max(0.05, front - tail))
			tracer.part.CFrame = CFrame.lookAt(centre, centre + tracer.dir)
			tracer.part.Transparency = 0
		end
	end
end

-- CreatorFx calls this before drawing a HandShot broadcast. True when it is the server's echo of a
-- round this client already drew (same shooter position, same direction, recent): skip it then.
function HandCombatController.claimEcho(origin: Vector3, direction: Vector3): boolean
	echoFilterUsed = true
	if #pending == 0 or typeof(origin) ~= "Vector3" or typeof(direction) ~= "Vector3" then
		return false
	end
	local t = os.clock()
	while #pending > 0 and t - pending[1].at > ECHO_WINDOW_SECONDS do
		table.remove(pending, 1)
	end
	local character = player.Character
	local head = if character then character:FindFirstChild("Head") else nil
	if not (head and head:IsA("BasePart")) then
		return false
	end
	if (origin - head.Position).Magnitude > CreatorConfig.Remote.OriginToleranceStuds or direction.Magnitude < 1e-3 then
		return false
	end
	local unit = direction.Unit
	for index, entry in pending do
		if entry.dir:Dot(unit) >= ECHO_DOT then
			table.remove(pending, index)
			return true
		end
	end
	return false
end

-- Punches and rounds ------------------------------------------------------------------------------

local function sideOf(value: string): HandSide
	return if value == "Left" then "Left" else "Right"
end

local function kindOf(value: string): PunchKind
	if value == "Cross" then
		return "Cross"
	elseif value == "Uppercut" then
		return "Uppercut"
	end
	return "Jab"
end

local function doPunch()
	local t = os.clock()
	if t < busyUntil then
		return -- stays queued; the step fires it when this punch ends
	end
	punchQueued = false
	local camera = workspace.CurrentCamera
	if camera == nil or not canAct() then
		return
	end
	local index = 1
	if lastIndex >= 1 and lastIndex < #COMBO and t - lastPunchAt <= HC.ComboWindowSeconds - WINDOW_MARGIN then
		index = lastIndex + 1
	end
	-- Nothing advances unless the request went out (CreatorClient drops one that is still cooling
	-- down or over the action budget); a held or buffered punch simply tries again next frame.
	if not CreatorClient.action("Punch", camera.CFrame.LookVector, index) then
		punchQueued = true
		return
	end
	local step = COMBO[index]
	lastIndex = index
	lastPunchAt = t
	busyUntil = t + step.seconds
	ViewmodelController.punch(sideOf(step.side), kindOf(step.kind), step.seconds)
	CameraController.kick(KICKS[step.kind] or 0)
	playSound(CreatorConfig.Assets.PunchSound, "Swing", PUNCH_VOLUME)
end

-- Where a round leaves from when the fists are not drawn (HQ third person): the camera when it sits
-- at the head, else the head (the server wants the origin near the head).
local function fallbackOrigin(camCF: CFrame): Vector3
	local character = player.Character
	local head = if character then character:FindFirstChild("Head") else nil
	if head and head:IsA("BasePart") and (camCF.Position - head.Position).Magnitude > CreatorConfig.Remote.OriginToleranceStuds * 0.5 then
		return head.Position
	end
	return camCF.Position
end

local function fireShot()
	local t = os.clock()
	if t < nextShotAt then
		shotQueued = true -- a tap between rounds fires as soon as the next one is due
		return
	end
	shotQueued = false
	local camera = workspace.CurrentCamera
	if camera == nil or not canAct() then
		return
	end
	local camCF = camera.CFrame
	local palm = ViewmodelController.handMuzzle("Right")
	local origin = if palm then palm.Position else fallbackOrigin(camCF)
	if not CreatorClient.action("HandShot", origin, camCF.LookVector) then
		shotQueued = true -- still cooling down: try again next frame, draw nothing
		return
	end
	-- Never closer than one interval on the client, so the server's per-call cooldown never drops it.
	nextShotAt = t + SHOT_INTERVAL
	ViewmodelController.handShot("Right")
	CameraController.kick(KICKS.Shot or 0)
	playSound(CreatorConfig.Assets.HandShotSound, "Fire", SHOT_VOLUME)
	predictRound(origin, camCF)
end

local function onPunchAbility(pressed: boolean, _input: InputObject?)
	if not pressed then
		punchHeld = false
		return
	end
	if not canAct() then
		return
	end
	punchHeld = true
	punchQueued = true
	doPunch()
end

local function onShotAbility(pressed: boolean, _input: InputObject?)
	if not pressed then
		shotHeld = false
		return
	end
	if not canAct() then
		return
	end
	shotHeld = true
	fireShot()
end

-- Keys --------------------------------------------------------------------------------------------

-- A mouse click meant for an on-screen button (menus, shop, console) is never a punch or a round.
local function overButton(input: InputObject): boolean
	local kind = input.UserInputType
	if kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.MouseButton2 then
		return false
	end
	if GuiService.MenuIsOpen then
		return true
	end
	if UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter then
		return false
	end
	local gui = player:FindFirstChildOfClass("PlayerGui")
	if gui == nil then
		return false
	end
	local position = input.Position
	for _, object in gui:GetGuiObjectsAtPosition(position.X, position.Y) do
		if (object:IsA("GuiButton") or object:IsA("TextBox")) and object.Visible then
			return true
		end
	end
	return false
end

-- Keys -> CreatorClient.press, like the HUD buttons. A Begin is sunk only when it starts a strike; its
-- Change / End / Cancel are then sunk too, and anything else passes on.
local function onKey(id: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
	-- Touch and mouse inputs carry the empty KeyCode (value 0).
	local key: EnumItem = if input.KeyCode.Value ~= 0 then input.KeyCode else input.UserInputType
	if state == Enum.UserInputState.Begin then
		if not canAct() or overButton(input) then
			return Enum.ContextActionResult.Pass
		end
		sunk[key] = true
		CreatorClient.press(id :: any, true, input)
		return Enum.ContextActionResult.Sink
	end
	if not sunk[key] then
		return Enum.ContextActionResult.Pass
	end
	if state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
		sunk[key] = nil
		CreatorClient.press(id :: any, false, input)
	end
	return Enum.ContextActionResult.Sink
end

local function bindKeys()
	ContextActionService:BindActionAtPriority(
		ACTION_PUNCH,
		function(_name: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
			return onKey("Punch", state, input)
		end,
		false,
		PRIORITY,
		table.unpack(CreatorConfig.Keys.Punch)
	)
	ContextActionService:BindActionAtPriority(
		ACTION_SHOT,
		function(_name: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
			return onKey("HandShot", state, input)
		end,
		false,
		PRIORITY,
		table.unpack(CreatorConfig.Keys.HandShot)
	)
end

local function unbindKeys()
	ContextActionService:UnbindAction(ACTION_PUNCH)
	ContextActionService:UnbindAction(ACTION_SHOT)
end

-- Lifecycle ---------------------------------------------------------------------------------------

local function deactivate()
	if not activeNow then
		return
	end
	activeNow = false
	unbindKeys()
	local connection = loop
	loop = nil
	if connection then
		connection:Disconnect()
	end
	releaseAll()
	lastIndex = 0
	busyUntil = 0
	clearTracers()
	ViewmodelController.setHandsMode(false)
end

local function step(dt: number)
	checkClock += dt
	if checkClock >= STATE_CHECK_SECONDS then
		checkClock = 0
		if not HandCombatController.active() then
			deactivate()
			return
		end
	end
	local t = os.clock()
	if (punchQueued or punchHeld) and t >= busyUntil then
		doPunch()
	end
	if (shotQueued or shotHeld) and t >= nextShotAt then
		fireShot()
	end
	stepTracers(dt)
end

local function activate()
	if activeNow then
		return
	end
	activeNow = true
	releaseAll()
	lastIndex = 0
	lastPunchAt = -math.huge
	busyUntil = 0
	nextShotAt = 0
	checkClock = 0
	ViewmodelController.setHandsMode(true, { arm = HC.ArmColor, glow = HC.KnuckleGlow })
	bindKeys()
	loop = RunService.Heartbeat:Connect(step)
end

local function refresh()
	if HandCombatController.active() then
		activate()
	else
		deactivate()
	end
end

local function watchCharacter(character: Model)
	local previous = diedConnection
	diedConnection = nil
	if previous then
		previous:Disconnect()
	end
	local humanoid = character:WaitForChild("Humanoid", 10)
	if humanoid and humanoid:IsA("Humanoid") and character == player.Character then
		diedConnection = humanoid.Died:Connect(deactivate)
	end
	refresh()
end

function HandCombatController.init()
	CreatorClient.ensure()
end

function HandCombatController.start()
	-- Registered once for the session (this controller owns Punch and HandShot for good).
	CreatorClient.registerAbility("Punch", onPunchAbility)
	CreatorClient.registerAbility("HandShot", onShotAbility)
	CreatorClient.Changed:Connect(function(_key: string, _value: any)
		refresh()
	end)
	FlowController.ViewChanged:Connect(function(_view: any, _previous: any)
		refresh()
	end)
	player.CharacterAdded:Connect(function(character: Model)
		task.spawn(watchCharacter, character)
	end)
	player.CharacterRemoving:Connect(function()
		deactivate() -- a new life starts with a fresh combo; the next CharacterAdded re-checks
	end)
	-- Losing focus or opening the Roblox menu mid-strike must not leave a fist or a round held.
	UserInputService.WindowFocusReleased:Connect(releaseAll)
	GuiService.MenuOpened:Connect(releaseAll)
	local character = player.Character
	if character then
		task.spawn(watchCharacter, character)
	end
	refresh()
end

return HandCombatController
