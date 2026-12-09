--!strict
-- BLACKLINE Ghost Module cloak, client visuals. GadgetSystem owns the cloak; this module only reads
-- the character attributes GhostStart / GhostUntil / GhostBroken (server time, Gadgets.GHOST_*).
-- Started by GadgetController (CloakFx.start); nothing else calls it.
--
--   Enemies: the body turns ForceField (Roblox's animated refraction shimmer) and nearly invisible
--     through LocalTransparencyModifier. Opacity is enemyMinVisible far away and standing still,
--     rising to enemyMaxVisible within shimmerNear..shimmerFar of the viewer or while the cloaked
--     player moves faster than shimmerSpeedMin..shimmerSpeedMax. It flickers per part, so the
--     outline is never steady and never fully gone. Their name tag hides.
--   Teammates: see-through (friendlyTransparency) with a blue Highlight tint.
--   Activation: a blue ripple band climbs the body over activateSeconds; each part flashes to the
--     hologram as the band passes, then settles into the cloaked look.
--   Decloak (timer, shot, damage, power, gadget): a short glitch over decloakSeconds (parts flicker
--     between hologram and normal, harder when GhostBroken says it was broken), then restored.
--   Local player: the first-person viewmodel (Camera.BlacklineViewmodel, built by
--     ViewmodelController) becomes a blue ForceField hologram; a ripple sweeps up the screen and
--     over the arms on activation, and glitch bars flicker on decloak. Their own body is hidden in
--     first person by Roblox's camera, so it is left alone (except footsteps).
--   Footsteps: the default character sounds in HumanoidRootPart (Running / Landing / Climbing) play
--     at footstepVolume while the cloak runs, on every client.
--
-- Every Material / Color / MeshPart.TextureID / SurfaceAppearance parent / Sound.Volume /
-- DisplayDistanceType changed here is stored first and put back when the cloak ends, the character
-- dies or despawns, or the part leaves the model. A value another script wrote meanwhile wins: the
-- stored original only replaces our own write (and an audit every AUDIT_SECONDS adopts such changes
-- as the new original). LocalTransparencyModifier is only written on other players' characters
-- (nothing else writes it there) and goes back to 0. The viewmodel's Transparency /
-- LocalTransparencyModifier stay ViewmodelController's.
-- Phone budget: no instances per frame; with nobody cloaked a frame is one attribute read per player.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local TeamUtil = require(Shared.Util.TeamUtil)
local Gadgets = require(Shared.Weapons.Gadgets)
local Sfx = require(script.Parent.Parent.Util.Sfx)

local player = Players.LocalPlayer

local CloakFx = {}

local DEF = Gadgets.get("ghost_module")

local function tune(value: number?, default: number): number
	return if value ~= nil then value else default
end

local ACTIVATE = math.max(0.05, tune(DEF and DEF.activateSeconds, 0.35))
local DECLOAK = math.max(0.05, tune(DEF and DEF.decloakSeconds, 0.35))
local FRIENDLY_T = tune(DEF and DEF.friendlyTransparency, 0.55)
local MIN_VISIBLE = tune(DEF and DEF.enemyMinVisible, 0.03)
local MAX_VISIBLE = tune(DEF and DEF.enemyMaxVisible, 0.16)
local NEAR = tune(DEF and DEF.shimmerNear, 8)
local FAR = math.max(NEAR + 0.01, tune(DEF and DEF.shimmerFar, 22))
local SPEED_MIN = tune(DEF and DEF.shimmerSpeedMin, 12)
local SPEED_MAX = math.max(SPEED_MIN + 0.01, tune(DEF and DEF.shimmerSpeedMax, 22))
local FOOTSTEP = tune(DEF and DEF.footstepVolume, 0.25)
local HOLO: Color3 = if DEF and DEF.holoColor then DEF.holoColor else Color3.fromRGB(90, 180, 255)
local RIPPLE = Color3.fromRGB(185, 230, 255) -- the bright band of the activation ripple

local HOLO_MATERIAL = Enum.Material.ForceField
local RIPPLE_BAND = 0.2 -- height of the ripple band, as a share of the body / screen
local MAX_LTM = 0.985 -- an enemy's cloak is never perfect
local AUDIT_SECONDS = 0.3
local GLITCH_RATE = 24 -- glitch flips per second
local VIEWMODEL_NAME = "BlacklineViewmodel"
local STEP_SOUNDS: { [string]: boolean } = { Running = true, Landing = true, Climbing = true }
local BODY_BOTTOM = 3 -- studs below the root where the body ripple starts
local BODY_SPAN = 5.5 -- studs from there to the top of the head

type Kind = "enemy" | "friend" | "own" | "viewmodel"

type PartSave = {
	material: Enum.Material, -- the original (re-read whenever our write is not showing)
	color: Color3,
	wroteMaterial: Enum.Material?, -- what this module last wrote (nil: the original shows)
	wroteColor: Color3?,
	stripped: boolean, -- TextureID cleared / SurfaceAppearances unparented
	texture: string?,
	appearances: { SurfaceAppearance }?,
	ltm: number, -- last LocalTransparencyModifier written (-1: never)
	height: number, -- 0 (feet / bottom of screen) .. 1 (head / top): ripple order
	seed: number,
}

type SoundSave = { original: number, wrote: number }

type View = {
	kind: Kind,
	model: Model,
	start: number,
	parts: { [BasePart]: PartSave },
	decals: { [Decal]: number }, -- last LocalTransparencyModifier written
	sounds: { [Sound]: SoundSave },
	highlight: Highlight?,
	humanoid: Humanoid?,
	nameMode: Enum.HumanoidDisplayDistanceType?,
	connections: { RBXScriptConnection },
	stamp: number,
	auditAt: number,
	decloaking: boolean,
	highlightFill: number,
}

type Screen = { gui: ScreenGui, ripple: Frame, bars: { Frame }, rippleOn: boolean, barsOn: boolean, barStep: number }

local bodies: { [Model]: View } = {}
local viewmodelView: View? = nil
local viewmodelRef: Model? = nil
local screen: Screen? = nil
local playerList: { Player } = {}
local frameStamp = 0

-- Helpers ------------------------------------------------------------------------------------------

local function hash01(n: number): number
	local x = math.sin(n * 12.9898 + 78.233) * 43758.5453
	return x - math.floor(x)
end

local function sameColor(a: Color3, b: Color3): boolean
	return math.abs(a.R - b.R) < 0.004 and math.abs(a.G - b.G) < 0.004 and math.abs(a.B - b.B) < 0.004
end

-- Puts our material / colour on a part, storing whichever original is showing first.
local function holo(part: BasePart, save: PartSave, material: Enum.Material, color: Color3)
	if save.wroteMaterial ~= material then
		if save.wroteMaterial == nil then
			save.material = part.Material
		end
		part.Material = material
		save.wroteMaterial = material
	end
	local wrote = save.wroteColor
	if wrote == nil or wrote ~= color then
		if wrote == nil then
			save.color = part.Color
		end
		part.Color = color
		save.wroteColor = color
	end
end

-- Back to the stored original, unless another script replaced our value meanwhile.
local function unholo(part: BasePart, save: PartSave)
	local wroteMaterial = save.wroteMaterial
	if wroteMaterial ~= nil then
		if part.Material == wroteMaterial then
			part.Material = save.material
		end
		save.wroteMaterial = nil
	end
	local wroteColor = save.wroteColor
	if wroteColor ~= nil then
		if sameColor(part.Color, wroteColor) then
			part.Color = save.color
		end
		save.wroteColor = nil
	end
end

-- Full hologram: no texture, no SurfaceAppearance (ForceField would show them as a pattern).
local function strip(part: BasePart, save: PartSave)
	if save.stripped then
		return
	end
	save.stripped = true
	if part:IsA("MeshPart") and part.TextureID ~= "" then
		save.texture = part.TextureID
		part.TextureID = ""
	end
	local list: { SurfaceAppearance }? = nil
	for _, child in part:GetChildren() do
		if child:IsA("SurfaceAppearance") then
			local l = list or {}
			list = l
			table.insert(l, child)
		end
	end
	if list then
		for _, appearance in list do
			appearance.Parent = nil
		end
	end
	save.appearances = list
end

local function unstrip(part: BasePart, save: PartSave)
	if not save.stripped then
		return
	end
	save.stripped = false
	local texture = save.texture
	if texture and part:IsA("MeshPart") and part.TextureID == "" then
		part.TextureID = texture
	end
	save.texture = nil
	local list = save.appearances
	if list and part.Parent ~= nil then -- a destroyed part keeps nothing to restore
		for _, appearance in list do
			if appearance.Parent == nil then
				appearance.Parent = part
			end
		end
	end
	save.appearances = nil
end

local function restorePart(view: View, part: BasePart, save: PartSave)
	unholo(part, save)
	unstrip(part, save)
	if save.ltm >= 0 and view.kind ~= "viewmodel" then
		part.LocalTransparencyModifier = 0
		save.ltm = -1
	end
end

local function restoreSound(sound: Sound, save: SoundSave)
	if math.abs(sound.Volume - save.wrote) < 0.001 then
		sound.Volume = save.original
	end
end

local function trackSound(view: View, sound: Sound)
	if view.sounds[sound] ~= nil or not STEP_SOUNDS[sound.Name] then
		return
	end
	local parent = sound.Parent
	if parent == nil or parent.Name ~= "HumanoidRootPart" then
		return
	end
	local original = sound.Volume
	local wrote = original * FOOTSTEP
	view.sounds[sound] = { original = original, wrote = wrote }
	sound.Volume = wrote
end

-- Ripple order of a part: body height above the feet, or screen height for the viewmodel.
local function heightOf(view: View, part: BasePart): number
	if view.kind == "viewmodel" then
		local camera = workspace.CurrentCamera
		if camera == nil then
			return 0
		end
		local point, _ = camera:WorldToViewportPoint(part.Position)
		local size = camera.ViewportSize
		return math.clamp(1 - point.Y / math.max(size.Y, 1), 0, 1)
	end
	local root = view.model:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return math.clamp((part.Position.Y - (root.Position.Y - BODY_BOTTOM)) / BODY_SPAN, 0, 1)
	end
	return 0
end

local function trackPart(view: View, part: BasePart, height: number)
	if view.parts[part] ~= nil then
		return
	end
	view.parts[part] = {
		material = part.Material,
		color = part.Color,
		wroteMaterial = nil,
		wroteColor = nil,
		stripped = false,
		texture = nil,
		appearances = nil,
		ltm = -1,
		height = height,
		seed = math.random(),
	}
end

local function track(view: View, item: Instance, height: number?)
	if item:IsA("BasePart") then
		-- Bodies: skip parts that never draw (the root, hidden handles), so ForceField can't show them.
		-- The viewmodel keeps all: ViewmodelController hides / shows its arms through Transparency.
		local hidden = view.kind ~= "viewmodel" and item.Transparency >= 0.999
		if view.kind ~= "own" and not hidden then
			trackPart(view, item, if height then height else heightOf(view, item))
		end
	elseif item:IsA("Decal") then
		if (view.kind == "enemy" or view.kind == "friend") and view.decals[item] == nil then
			view.decals[item] = -1
		end
	elseif item:IsA("Sound") then
		if view.kind ~= "viewmodel" then
			trackSound(view, item)
		end
	elseif item:IsA("SurfaceAppearance") then
		-- A new appearance on a part that already shows the full hologram: take it off too (next
		-- frame; re-parenting inside DescendantAdded is not allowed).
		local parent = item.Parent
		local save = if parent and parent:IsA("BasePart") then view.parts[parent] else nil
		if save and save.stripped then
			local held: PartSave = save
			task.defer(function()
				if held.stripped and item.Parent == parent then
					local list = held.appearances or {}
					held.appearances = list
					table.insert(list, item)
					item.Parent = nil
				end
			end)
		end
	end
end

local function untrack(view: View, item: Instance)
	if item:IsA("BasePart") then
		local save = view.parts[item]
		if save then
			restorePart(view, item, save)
			view.parts[item] = nil
		end
	elseif item:IsA("Decal") then
		if view.decals[item] ~= nil then
			item.LocalTransparencyModifier = 0
			view.decals[item] = nil
		end
	elseif item:IsA("Sound") then
		local save = view.sounds[item]
		if save then
			restoreSound(item, save)
			view.sounds[item] = nil
		end
	end
end

local function newView(kind: Kind, model: Model, start: number): View
	local view: View = {
		kind = kind,
		model = model,
		start = start,
		parts = {},
		decals = {},
		sounds = {},
		highlight = nil,
		humanoid = model:FindFirstChildOfClass("Humanoid"),
		nameMode = nil,
		connections = {},
		stamp = frameStamp,
		auditAt = os.clock() + AUDIT_SECONDS,
		decloaking = false,
		highlightFill = -1,
	}
	for _, item in model:GetDescendants() do
		track(view, item, nil)
	end
	table.insert(
		view.connections,
		model.DescendantAdded:Connect(function(item: Instance)
			track(view, item, 0)
		end)
	)
	table.insert(
		view.connections,
		model.DescendantRemoving:Connect(function(item: Instance)
			untrack(view, item)
		end)
	)
	local humanoid = view.humanoid
	if kind == "enemy" and humanoid then
		view.nameMode = humanoid.DisplayDistanceType
	end
	if kind == "friend" then
		local highlight = Instance.new("Highlight")
		highlight.Name = "BlacklineCloak"
		highlight.FillColor = HOLO
		highlight.FillTransparency = 1
		highlight.OutlineColor = HOLO
		highlight.OutlineTransparency = 1
		highlight.DepthMode = Enum.HighlightDepthMode.Occluded
		highlight.Parent = model
		view.highlight = highlight
	end
	return view
end

local function release(view: View)
	for _, connection in view.connections do
		connection:Disconnect()
	end
	table.clear(view.connections)
	for part, save in view.parts do
		restorePart(view, part, save)
	end
	table.clear(view.parts)
	for decal in view.decals do
		decal.LocalTransparencyModifier = 0
	end
	table.clear(view.decals)
	for sound, save in view.sounds do
		restoreSound(sound, save)
	end
	table.clear(view.sounds)
	local highlight = view.highlight
	if highlight then
		highlight:Destroy()
		view.highlight = nil
	end
	local humanoid = view.humanoid
	local nameMode = view.nameMode
	if humanoid and nameMode and humanoid.DisplayDistanceType == Enum.HumanoidDisplayDistanceType.None then
		humanoid.DisplayDistanceType = nameMode
	end
	view.nameMode = nil
end

-- Another script changed a property we hold: adopt its value as the original, then re-apply.
local function audit(view: View)
	for part, save in view.parts do
		local wroteMaterial = save.wroteMaterial
		if wroteMaterial ~= nil and part.Material ~= wroteMaterial then
			save.wroteMaterial = nil
		end
		local wroteColor = save.wroteColor
		if wroteColor ~= nil and not sameColor(part.Color, wroteColor) then
			save.wroteColor = nil
		end
		if save.stripped and part:IsA("MeshPart") and part.TextureID ~= "" then
			save.texture = part.TextureID
			part.TextureID = ""
		end
	end
	for sound, save in view.sounds do
		if math.abs(sound.Volume - save.wrote) >= 0.001 then
			save.original = sound.Volume
			save.wrote = save.original * FOOTSTEP
			sound.Volume = save.wrote
		end
	end
end

local function setLtm(part: BasePart, save: PartSave, value: number)
	if math.abs(value - save.ltm) > 0.004 then
		part.LocalTransparencyModifier = value
		save.ltm = value
	end
end

-- Frame update ------------------------------------------------------------------------------------

-- 0..1: how much shimmer an enemy viewer gets (close, or the cloaked player moving fast).
local function revealOf(view: View, eye: Vector3): number
	local root = view.model:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return 0
	end
	local distance = (root.Position - eye).Magnitude
	local near = 1 - math.clamp((distance - NEAR) / (FAR - NEAR), 0, 1)
	local v = root.AssemblyLinearVelocity
	local speed = math.sqrt(v.X * v.X + v.Z * v.Z)
	local moving = math.clamp((speed - SPEED_MIN) / (SPEED_MAX - SPEED_MIN), 0, 1)
	return math.max(near, moving)
end

local function glitchShare(character: Model, untilAt: number): number
	local broken = character:GetAttribute(Gadgets.GHOST_BROKEN)
	return if typeof(broken) == "number" and broken >= untilAt - 0.5 then 0.8 else 0.5
end

local function updateView(view: View, character: Model, now: number, untilAt: number, t: number, eye: Vector3)
	local kind = view.kind
	if kind == "own" then
		return -- footsteps only (set when tracked)
	end
	local p = (now - view.start) / ACTIVATE * (1 + RIPPLE_BAND)
	local activating = p < 1 + RIPPLE_BAND
	local decloak = if now >= untilAt then math.clamp((now - untilAt) / DECLOAK, 0, 1) else -1
	local glitchStep = math.floor(t * GLITCH_RATE)
	local share = if decloak >= 0 then glitchShare(character, untilAt) * (1 - decloak) else 0
	local visible = 0
	if kind == "enemy" then
		visible = MIN_VISIBLE + (MAX_VISIBLE - MIN_VISIBLE) * revealOf(view, eye)
	end
	if decloak >= 0 and not view.decloaking then
		view.decloaking = true
		for part, save in view.parts do
			unstrip(part, save) -- the body comes back with its own textures; the glitch flips materials
		end
	end
	local body = kind == "enemy" or kind == "friend"
	for part, save in view.parts do
		local ltm = 0
		if decloak >= 0 then
			local on = hash01(glitchStep + save.seed * 97) < share
			if on then
				holo(part, save, HOLO_MATERIAL, HOLO)
			else
				unholo(part, save)
			end
			if kind == "enemy" then
				ltm = if on then 0.35 * (1 - decloak) else 0.6 * (1 - decloak)
			elseif kind == "friend" then
				ltm = FRIENDLY_T * (1 - decloak)
			end
		elseif activating and p < save.height then
			unholo(part, save) -- the ripple has not reached this part yet
		elseif activating and p - save.height < RIPPLE_BAND then
			holo(part, save, if kind == "viewmodel" then Enum.Material.Neon else HOLO_MATERIAL, RIPPLE)
			if kind ~= "friend" then
				strip(part, save)
			end
		elseif kind == "enemy" then
			holo(part, save, HOLO_MATERIAL, HOLO)
			strip(part, save)
			local flicker = 0.6 + 0.4 * math.sin(t * 17 + save.seed * 40)
			ltm = math.min(MAX_LTM, 1 - visible * flicker)
		elseif kind == "friend" then
			unholo(part, save)
			ltm = FRIENDLY_T
		else -- viewmodel: a steady blue hologram (ForceField animates its own shimmer)
			holo(part, save, HOLO_MATERIAL, HOLO)
			strip(part, save)
		end
		if body then
			setLtm(part, save, ltm)
		end
	end
	if not body then
		return
	end
	-- Face decals and the like: hidden from enemies once the ripple has passed the head.
	local decalLtm: number
	if decloak >= 0 then
		decalLtm = (if kind == "enemy" then 1 else FRIENDLY_T) * (1 - decloak)
	elseif kind == "enemy" then
		decalLtm = if p >= 0.85 then 1 else 0
	else
		decalLtm = if p >= 0.85 then FRIENDLY_T else 0
	end
	for decal, last in view.decals do
		if math.abs(last - decalLtm) > 0.004 then
			decal.LocalTransparencyModifier = decalLtm
			view.decals[decal] = decalLtm
		end
	end
	local highlight = view.highlight
	if highlight then
		local amount = if decloak >= 0 then 1 - decloak else math.clamp(p, 0, 1)
		local fill = 1 - 0.3 * amount
		if math.abs(fill - view.highlightFill) > 0.01 then
			view.highlightFill = fill
			highlight.FillTransparency = fill
			highlight.OutlineTransparency = 1 - 0.6 * amount
		end
	end
	local humanoid = view.humanoid
	if kind == "enemy" and humanoid and view.nameMode then
		local hide = decloak < 0
		local want = if hide then Enum.HumanoidDisplayDistanceType.None else view.nameMode
		if humanoid.DisplayDistanceType ~= want then
			humanoid.DisplayDistanceType = want
		end
	end
end

-- Local screen: a ripple band up the screen on activation, glitch bars on decloak.
local function updateScreen(start: number?, untilAt: number?, now: number, t: number)
	local s = screen
	if s == nil then
		return
	end
	local rippleOn = false
	local barsOn = false
	if start and untilAt then
		local p = (now - start) / ACTIVATE * (1 + RIPPLE_BAND)
		rippleOn = p >= 0 and p < 1 + RIPPLE_BAND and now < untilAt
		if rippleOn then
			s.ripple.Position = UDim2.fromScale(0, 1 - p)
		end
		local decloak = (now - untilAt) / DECLOAK
		barsOn = decloak >= 0 and decloak < 1
		if barsOn then
			local step = math.floor(t * GLITCH_RATE)
			if step ~= s.barStep then
				s.barStep = step
				for index, bar in s.bars do
					local seed = step * 3.7 + index * 11.3
					bar.Visible = hash01(seed) < 0.75 * (1 - decloak)
					bar.Position = UDim2.fromScale((hash01(seed + 1) - 0.5) * 0.08, hash01(seed + 2))
					bar.Size = UDim2.fromScale(1, 0.006 + 0.025 * hash01(seed + 3))
					bar.BackgroundTransparency = 0.35 + 0.5 * decloak
				end
			end
		end
	end
	if rippleOn ~= s.rippleOn then
		s.rippleOn = rippleOn
		s.ripple.Visible = rippleOn
	end
	if barsOn ~= s.barsOn then
		s.barsOn = barsOn
		if not barsOn then
			for _, bar in s.bars do
				bar.Visible = false
			end
		end
	end
end

local function findViewmodel(): Model?
	local camera = workspace.CurrentCamera
	local found = if camera then camera:FindFirstChild(VIEWMODEL_NAME) else nil
	if found and found:IsA("Model") then
		viewmodelRef = found
	end
	return viewmodelRef
end

local function kindFor(other: Player, myTeam: string?): Kind
	if other == player then
		return "own"
	end
	if myTeam ~= nil and TeamUtil.teamOf(other) == myTeam then
		return "friend"
	end
	return "enemy"
end

local function step()
	frameStamp += 1
	local stamp = frameStamp
	local now = workspace:GetServerTimeNow()
	local t = os.clock()
	local camera = workspace.CurrentCamera
	local eye = if camera then camera.CFrame.Position else Vector3.zero
	local myTeam: string? = TeamUtil.teamOf(player)
	local myStart: number? = nil
	local myUntil: number? = nil
	for _, other in playerList do
		local character = other.Character
		if character == nil then
			continue
		end
		local start = character:GetAttribute(Gadgets.GHOST_START)
		if typeof(start) ~= "number" then
			continue
		end
		local untilAt = character:GetAttribute(Gadgets.GHOST_UNTIL)
		if typeof(untilAt) ~= "number" or now < start or now >= untilAt + DECLOAK or character.Parent == nil then
			continue
		end
		local view = bodies[character]
		local humanoid = if view then view.humanoid else character:FindFirstChildOfClass("Humanoid")
		if humanoid == nil or humanoid.Health <= 0 then
			continue -- death restores at once (no decloak glitch on a body)
		end
		local kind = kindFor(other, myTeam)
		if view and (view.start ~= start or view.kind ~= kind) then
			release(view)
			bodies[character] = nil
			view = nil
		end
		if view == nil then
			local created = newView(kind, character, start)
			bodies[character] = created
			view = created
			local root = character:FindFirstChild("HumanoidRootPart")
			if now - start < 0.6 then
				if kind == "own" then
					Sfx.play("Switch", nil, 0.5)
				elseif root and root:IsA("BasePart") then
					Sfx.play("Switch", root.Position, 0.35)
				end
			end
		end
		local v = view :: View
		v.stamp = stamp
		if t >= v.auditAt then
			v.auditAt = t + AUDIT_SECONDS
			audit(v)
		end
		updateView(v, character, now, untilAt, t, eye)
		if other == player then
			myStart, myUntil = start, untilAt
			-- The viewmodel hologram.
			local model = findViewmodel()
			local vm = viewmodelView
			if vm and (vm.start ~= start or vm.model ~= model) then
				release(vm)
				viewmodelView = nil
				vm = nil
			end
			if vm == nil and model then
				vm = newView("viewmodel", model, start)
				viewmodelView = vm
			end
			if vm then
				vm.stamp = stamp
				if t >= vm.auditAt then
					vm.auditAt = t + AUDIT_SECONDS
					audit(vm)
				end
				updateView(vm, character, now, untilAt, t, eye)
			end
		end
	end
	for character, view in bodies do
		if view.stamp ~= stamp then
			release(view)
			bodies[character] = nil
		end
	end
	local vm = viewmodelView
	if vm and vm.stamp ~= stamp then
		release(vm)
		viewmodelView = nil
	end
	updateScreen(myStart, myUntil, now, t)
end

local function buildScreen()
	local playerGui = player:WaitForChild("PlayerGui")
	local gui = Instance.new("ScreenGui")
	gui.Name = "BlacklineCloakFx"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 5
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	local ripple = Instance.new("Frame")
	ripple.Name = "Ripple"
	ripple.AnchorPoint = Vector2.new(0, 0.5)
	ripple.Size = UDim2.fromScale(1, RIPPLE_BAND)
	ripple.BackgroundColor3 = RIPPLE
	ripple.BorderSizePixel = 0
	ripple.Visible = false
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.5, 0.55),
		NumberSequenceKeypoint.new(1, 1),
	})
	gradient.Parent = ripple
	ripple.Parent = gui
	local bars: { Frame } = {}
	for index = 1, 3 do
		local bar = Instance.new("Frame")
		bar.Name = "Glitch" .. index
		bar.BackgroundColor3 = if index == 2 then RIPPLE else HOLO
		bar.BorderSizePixel = 0
		bar.Size = UDim2.fromScale(1, 0.01)
		bar.Visible = false
		bar.Parent = gui
		table.insert(bars, bar)
	end
	gui.Parent = playerGui
	screen = { gui = gui, ripple = ripple, bars = bars, rippleOn = false, barsOn = false, barStep = -1 }
end

function CloakFx.start()
	for _, other in Players:GetPlayers() do
		table.insert(playerList, other)
	end
	Players.PlayerAdded:Connect(function(other: Player)
		if table.find(playerList, other) == nil then
			table.insert(playerList, other)
		end
	end)
	Players.PlayerRemoving:Connect(function(other: Player)
		local index = table.find(playerList, other)
		if index then
			table.remove(playerList, index)
		end
	end)
	task.spawn(buildScreen)
	RunService.RenderStepped:Connect(step)
end

return CloakFx
