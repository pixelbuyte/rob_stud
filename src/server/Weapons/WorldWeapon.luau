--!strict
-- Third-person weapon on a character (players and bots). The server builds it, so it
-- replicates to every client, including late joiners.
--   UpperTorso --Motor6D "BlacklineHold"--> Handle (sits on the Grip socket)
--   IKControls on the Humanoid pull RightHand to the Grip socket and LeftHand to the Support
--   socket, so the character holds the gun two-handed with no authored animation.
-- Every client re-poses BlacklineHold.C0 each frame from the character's "AimPitch" attribute
-- (CharacterRigController), so other players' guns follow where they look.
-- World weapon parts are CanQuery = false: they never block or absorb shots.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Registry = require(Shared.Weapons.Registry)
local RigBuilder = require(Shared.Weapons.RigBuilder)

local WorldWeapon = {}

WorldWeapon.MODEL_NAME = "BlacklineWorldWeapon"
WorldWeapon.TAG = "BlacklineArmed"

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

function WorldWeapon.attach(character: Model, def: Registry.Def)
	WorldWeapon.remove(character)
	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso")
	if not (torso and torso:IsA("BasePart")) then
		return
	end
	local built = RigBuilder.build(def.asset)
	local model = built.model
	model.Name = WorldWeapon.MODEL_NAME
	if def.displayScale and def.displayScale ~= 1 then
		model:ScaleTo(def.displayScale) -- scales about the Handle, so the Grip stays in the hand
	end
	model:SetAttribute("WeaponId", def.id)

	local hold = Instance.new("Motor6D")
	hold.Name = "BlacklineHold"
	hold.Part0 = torso
	hold.Part1 = built.handle
	hold.C0 = RigBuilder.worldHoldC0(def, 0)
	model:PivotTo(torso.CFrame * hold.C0) -- moves every part with the Handle before the joint takes over
	hold.Parent = built.handle
	model.Parent = character
	character:SetAttribute("BlacklineWeapon", def.id)

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.RigType == Enum.HumanoidRigType.R15 then
		setIK(humanoid, character, "Right", built.sockets.Grip)
		local twoHanded = def.slot ~= "Melee" and built.sockets.Support ~= nil
		setIK(humanoid, character, "Left", if twoHanded then built.sockets.Support else nil)
	end
	CollectionService:AddTag(character, WorldWeapon.TAG)
end

return WorldWeapon
