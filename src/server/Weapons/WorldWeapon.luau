--!strict
-- Third-person weapon on a character (players and bots). The server builds it, so it
-- replicates to every client, including late joiners.
--   UpperTorso --Motor6D "BlacklineHold"--> Handle (sits on the Grip socket)
--   IKControls on the Humanoid pull RightHand to the Grip socket and LeftHand to the Support
--   socket, so the character holds the gun two-handed with no authored animation.
-- Every client re-poses BlacklineHold.C0 each frame from the character's "AimPitch" attribute
-- (CharacterRigController), so other players' guns follow where they look.
-- A prepared gadget (quickbar slot 4) is held the same way, one-handed: the model carries a
-- "GadgetId" attribute instead of "WeaponId", and its hold comes from Gadgets.worldHoldC0.
-- World weapon parts are CanQuery = false: they never block or absorb shots.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Gadgets = require(Shared.Weapons.Gadgets)
local Registry = require(Shared.Weapons.Registry)
local RigBuilder = require(Shared.Weapons.RigBuilder)
local Skins = require(Shared.Skins)

local WorldWeapon = {}

WorldWeapon.MODEL_NAME = "BlacklineWorldWeapon"
WorldWeapon.TAG = "BlacklineArmed"

local function hasRig(asset: string): boolean
	return RigBuilder.rigFor(asset) ~= nil
end

local function setIK(humanoid: Humanoid, character: Model, side: string, target: Attachment?)
	local name = "BlacklineIK_" .. side
	local existing = humanoid:FindFirstChild(name)
	local ik: IKControl
	if existing and existing:IsA("IKControl") then
		ik = existing
	else
		ik = Instance.new("IKControl")
		ik.Name = name
		ik.Type = Enum.IKControlType.Position
		ik.Priority = 10
		ik.Parent = humanoid
	end
	local upper = character:FindFirstChild(side .. "UpperArm")
	local hand = character:FindFirstChild(side .. "Hand")
	local gripAttachment = if hand then hand:FindFirstChild(side .. "GripAttachment") else nil
	ik.ChainRoot = upper
	ik.EndEffector = gripAttachment or hand
	ik.Target = target
	ik.Enabled = target ~= nil and upper ~= nil and hand ~= nil
end

function WorldWeapon.remove(character: Model)
	local old = character:FindFirstChild(WorldWeapon.MODEL_NAME)
	if old then
		old:Destroy()
	end
end

-- Joins a built model's Handle to the torso with the "BlacklineHold" motor and parents it.
local function mount(character: Model, torso: BasePart, model: Model, handle: BasePart, c0: CFrame)
	model.Name = WorldWeapon.MODEL_NAME
	local hold = Instance.new("Motor6D")
	hold.Name = "BlacklineHold"
	hold.Part0 = torso
	hold.Part1 = handle
	hold.C0 = c0
	model:PivotTo(torso.CFrame * hold.C0) -- moves every part with the Handle before the joint takes over
	hold.Parent = handle
	model.Parent = character
end

local function torsoOf(character: Model): BasePart?
	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso")
	return if torso and torso:IsA("BasePart") then torso else nil
end

function WorldWeapon.attach(character: Model, def: Registry.Def)
	WorldWeapon.remove(character)
	local torso = torsoOf(character)
	if torso == nil then
		return
	end
	local ok, result = pcall(RigBuilder.build, Registry.rigAsset(def, hasRig))
	if not ok then
		warn("[Blackline] world weapon rig failed for " .. def.id .. ": " .. tostring(result))
		return
	end
	local built: RigBuilder.Built = result
	local model = built.model
	-- The owner's weapon skin (cosmetic; shared/Skins.luau).
	Skins.apply(built.parts, Skins.equippedBy(game:GetService("Players"):GetPlayerFromCharacter(character), def.id))
	if def.displayScale and def.displayScale ~= 1 then
		model:ScaleTo(def.displayScale) -- scales about the Handle, so the Grip stays in the hand
	end
	model:SetAttribute("WeaponId", def.id)
	mount(character, torso, model, built.handle, RigBuilder.worldHoldC0(def, 0))
	character:SetAttribute("BlacklineWeapon", def.id)

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.RigType == Enum.HumanoidRigType.R15 then
		setIK(humanoid, character, "Right", built.sockets.Grip)
		local twoHanded = def.slot ~= "Melee" and built.sockets.Support ~= nil
		setIK(humanoid, character, "Left", if twoHanded then built.sockets.Support else nil)
	end
	CollectionService:AddTag(character, WorldWeapon.TAG)
end

-- Slot 4 prepared: the gadget in the right hand, the left hand free.
function WorldWeapon.attachGadget(character: Model, gadgetId: string)
	WorldWeapon.remove(character)
	local torso = torsoOf(character)
	if torso == nil then
		return
	end
	local held = Gadgets.buildHeld(gadgetId)
	if held.fit ~= 1 then
		held.model:ScaleTo(held.fit)
	end
	held.model:SetAttribute("GadgetId", gadgetId)
	mount(character, torso, held.model, held.handle, Gadgets.worldHoldC0(0))
	character:SetAttribute("BlacklineWeapon", gadgetId)

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.RigType == Enum.HumanoidRigType.R15 then
		setIK(humanoid, character, "Right", held.grip)
		setIK(humanoid, character, "Left", nil)
	end
	CollectionService:AddTag(character, WorldWeapon.TAG)
end

return WorldWeapon
