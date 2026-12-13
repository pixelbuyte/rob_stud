--!strict
-- Remotes are declared once here and created by the server at startup.
-- Clients only ever wait for them; they never create remotes.
--
-- Client -> Server
--   WeaponFire(seq: number, origin: Vector3, direction: Vector3, seed: number, aiming: boolean,
--              claimedPart: BasePart?, claimedPos: Vector3?)
--   WeaponMelee(direction: Vector3)
--   WeaponReload()
--   WeaponEquip(slot: "Primary" | "Secondary" | "Melee" | "Gadget")   [Gadget prepares Equipped_Gadget1]
--   AimPitch(pitch: number)   [unreliable, ~10 Hz; drives other players' third-person aim]
--   Player flow (docs/blackline/FLOW_SPEC.md): FlowEnterHQ(), FlowReturnHQ(), QueueJoin(), QueueLeave(),
--     BriefingReady(), ShopBuy(itemIds), ShopEquip(itemId), ShopWishlist(itemId, on), DailyClaim(), SettingsSave(settings),
--     ResultsRequest()
--   Equipment flow (docs/blackline/EQUIPMENT_SPEC.md): MeleeAbility(aim: Vector3?) (SKILLS_V2.md), TeamPick("Red" | "Blue"),
--     CrouchState(on: boolean), LeaderboardRequest(period, stat); server -> client PowerFx(...), LeaderboardData(...)
--   Design shop (docs/blackline/DESIGN_SHOP.md): DesignOutfitSet(assetIds: {number}) wears Roblox catalog items
--     (empty = the player's own avatar), DesignCartBuy(assetIds: {number}) opens Roblox's bulk purchase prompt
--     (PromptBulkPurchase is server-only); both answer with FlowNotice OutfitSaved / OutfitError / CartError.
--   Revive tokens (docs/blackline/REVIVE_SHOP.md): ReviveBuy(opId: string, sku: string, shownPrice: number,
--     priceVersion: number) buys with Credits; ReviveToken(action: "Use" | "Respawn", ticket: number) on the
--     downed / death panel; answers are FlowNotice ReviveBought / ReviveBuyError / ReviveUsed / ReviveUseError.
--   VoteCast(arenaId: string)   [post-match map vote; one live vote per player, changeable]
--   LoadoutSelect(slot: "Primary" | "Secondary" | "Melee", weaponId: string)
--   GadgetUse(gadgetId: string, look: Vector3)   [using the drone again while it flies recalls it]
--   DroneFire(kind: "gun" | "grenade", direction: Vector3)   [the pilot fires from their drone]
--   DroneControl(position: Vector3, yaw: number, pitch: number)   [unreliable, ~20 Hz; the pilot's predicted pose]
--   BikeControl(position: Vector3, yaw: number)   [unreliable, ~20 Hz; the NIGHTSHIFT rider's predicted ground pose]
--   BikeFire(direction: Vector3)   BikeExit()   [NIGHTSHIFT side pods / get off]
-- Server -> Client
--   WeaponState({ equipped, ack, equipIn, armed, gadget, weapons = { [slot] = { id, ammo, reserve, reload } } })
--   GadgetResult(gadgetId: string, ok: boolean)
--   FlowNotice(kind: string, text: string)   Results(payload)   (player flow)
--   HitConfirm(kind: Types.HitKind)
--   Damaged(fromPosition: Vector3)
--   KillFeed(killer: string, killerTeam: string, victim: string, victimTeam: string)
--   Announce(announcement: Types.Announcement)
--   ShotFx(shooter: Player | Model, origin: Vector3, hit: Vector3 | { Vector3 }, team: string, weaponId: string)   [unreliable]
-- [Bellvine] Monastery greenhouse trap (docs/blackline/ENCOUNTERS.md)
--   BellvineHelp()   client -> server: the held player's Call for Help (rate-limited, only while held)
--   BellvineRescuePing(active: boolean, position: Vector3?, trappedName: string?, endsAt: number?)
--     server -> teammates: show / clear the "Rescue at Greenhouse" waypoint
--   BellvineInvite(message: string)   server -> the held player: open the Roblox friend-invite prompt
-- [RoofGnawer] Monastery rooftop dragon (docs/blackline/ENCOUNTERS.md)
--   DragonAction(action: "Claim" | "Flame" | "Dismount")   client -> server (rate-limited; server re-checks all)
--   DragonControl(position: Vector3, yaw: number)   [unreliable, ~20 Hz; the rider's predicted pose]
--   DragonFx(kind: string, model: Model, a: any?, b: any?)   server -> clients: "Impact" (centre, radius),
--     "FlameWindup" (seconds), "FlameBurst" (origin, direction), "Screech"
-- [Creator] Creator mode (docs/blackline/CREATOR_MODE.md; authorized creators only, server re-checks everything)
--   CreatorToggle(toggleId: string, on: boolean)   client -> server (rate-limited)
--   CreatorAction(actionId: string, a: any?, b: any?, c: any?)   client -> server (rate-limited, per-action schema)
--   CreatorFx(kind: string, ...)   server -> clients: creator visuals (contract section 2.6)
-- [Cinematic] Companion skills (PortWildlifeSystem -> client CompanionSkillFx; visuals only, the server owns
-- every result). CompanionSkillFx(kind: string, a: any?, b: any?, c: any?, d: any?):
--   "Rings"(eagle: Model, target: Model, travel: number, hold: number)   ring trap: rings fly, clamp, blue beam
--   "Release"(target: Model)                                          a ring trap or carry on it ended early
--                                                                     (or the rings missed): visuals fade
--   "Toss"(target: Model, height: number, seconds: number)            Cairn's horn toss
--   "Carry"(eagle: Model, target: Model, seconds: number)             talons grip the target (dive + carry)
--   "Slam"(centre: Vector3, radius: number)                           shock ring and dust
--   "Drop"(at: Vector3, lava: boolean)                                lava splash or dust on landing
--   "Shake"(intensity: number, seconds: number)                       sent only to the players who feel it
--   "Sky"(eagle: Model, target: Model, clamp: number, telegraph: number)   sky lightning: rings fly, clamp,
--                                                                     a blue glow column for `telegraph`
--   "Bolt"(at: Vector3, height: number)                               the lightning strike from `height` up
--   "Howl"(wolf: Model, radius: number)                               Frostfang's moon howl ring
--   "Scan"(wolf: Model, radius: number)                               Anubis's cyan sonar ring
--   "Pin"(target: Model, seconds: number)                             Shadow Pounce pin (shadow ring)
--   "Frost"(target: Model, seconds: number)                           Frost Fang: icy shell while slowed
--   "Emp"(target: Model, seconds: number)                             EMP Bite: cyan sparks while offline
--   "Beam"(from: Vector3, to: Vector3)                                Anubis's gold and cyan judgment beam
--   Clients check every argument (kind, Instance class, finite and clamped numbers). Nothing listens on
--   the server side: a client firing it is ignored.
-- [Cinematic] Companion unlock cinematics and looks:
--   CompanionLook(companionId: string, look: string)   client -> server: picks the look ("A" | "B") of an
--     owned companion (CinematicConfig.Variants), like a free skin. Rate-limited; answers FlowNotice
--     ShopEquipped / ShopEquipError; saved in profile.equipped["look:<id>"], mirrored as CompanionLook_<id>.
--   CinematicCue(kind: string, id: string?, look: string?)   server -> client: "unlock" after a companion
--     purchase (ShopSystem; waits for the HQ); "replay" from /cwunlock (plays at once); "partner" /
--     "rivals" / "stop" from /cwvignette (Studio only).
--     Purely visual: the client plays client-only scenes; nothing is sent back.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

export type EventName =
	| "HQEmote"
	| "GadgetUpgradeBuy"
	| "WeaponFire"
	| "WeaponMelee"
	| "WeaponReload"
	| "WeaponEquip"
	| "WeaponState"
	| "GadgetUse"
	| "DroneFire"
	| "BikeFire"
	| "BikeExit"
	| "VoteCast"
	| "MeleeAbility"
	| "PowerFx"
	| "TeamPick"
	| "CrouchState"
	| "LeaderboardRequest"
	| "LeaderboardData"
	| "FlowEnterHQ"
	| "FlowReturnHQ"
	| "QueueJoin"
	| "QueueLeave"
	| "BriefingReady"
	| "ShopBuy"
	| "ShopEquip"
	| "ShopWishlist"
	| "DesignOutfitSet"
	| "DesignCartBuy"
	| "DailyClaim"
	| "SettingsSave"
	| "FlowNotice"
	| "Results"
	| "ResultsRequest"
	| "LoadoutSelect"
	| "GadgetResult"
	| "HitConfirm"
	| "Damaged"
	| "KillFeed"
	| "Announce"
	| "ReviveBuy"
	| "ReviveToken"
	-- [Bellvine] Monastery greenhouse trap (BellvineSystem / BellvineController)
	| "BellvineHelp"
	| "BellvineRescuePing"
	| "BellvineInvite"
	-- [RoofGnawer] Monastery dragon (RoofGnawerSystem / RoofGnawerController)
	| "DragonAction"
	| "DragonFx"
	-- [Creator] creator mode (CreatorSystem / CreatorClient / CreatorFx)
	| "CreatorToggle"
	| "CreatorAction"
	| "CreatorFx"
	-- [Cinematic] companion skill visuals (PortWildlifeSystem / CompanionSkillFx)
	| "CompanionSkillFx"
	| "CompanionLook"
	| "CinematicCue"
export type UnreliableName = "ShotFx" | "AimPitch" | "DroneControl" | "BikeControl" | "DragonControl" -- [RoofGnawer] DragonControl

local EVENTS: { EventName } = {
	"HQEmote",
	"GadgetUpgradeBuy",
	"WeaponFire",
	"WeaponMelee",
	"WeaponReload",
	"WeaponEquip",
	"WeaponState",
	"GadgetUse",
	"DroneFire",
	"BikeFire",
	"BikeExit",
	"VoteCast",
	"MeleeAbility",
	"PowerFx",
	"TeamPick",
	"CrouchState",
	"LeaderboardRequest",
	"LeaderboardData",
	"FlowEnterHQ",
	"FlowReturnHQ",
	"QueueJoin",
	"QueueLeave",
	"BriefingReady",
	"ShopBuy",
	"ShopEquip",
	"ShopWishlist",
	"DesignOutfitSet",
	"DesignCartBuy",
	"DailyClaim",
	"SettingsSave",
	"FlowNotice",
	"Results",
	"ResultsRequest",
	"LoadoutSelect",
	"GadgetResult",
	"HitConfirm",
	"Damaged",
	"KillFeed",
	"Announce",
	"ReviveBuy",
	"ReviveToken",
	-- [Bellvine]
	"BellvineHelp",
	"BellvineRescuePing",
	"BellvineInvite",
	-- [RoofGnawer]
	"DragonAction",
	"DragonFx",
	-- [Creator]
	"CreatorToggle",
	"CreatorAction",
	"CreatorFx",
	-- [Cinematic]
	"CompanionSkillFx",
	"CompanionLook",
	"CinematicCue",
}
local UNRELIABLE: { UnreliableName } = { "ShotFx", "AimPitch", "DroneControl", "BikeControl", "DragonControl" } -- [RoofGnawer] DragonControl

local FOLDER_NAME = "CrosswireNet"

local Net = {}

local folder: Instance? = nil
local cache: { [string]: Instance } = {}

local function getFolder(): Instance
	if folder then
		return folder
	end
	if RunService:IsServer() then
		local existing = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
		if existing and existing:IsA("Folder") then
			folder = existing
		else
			local created = Instance.new("Folder")
			created.Name = FOLDER_NAME
			created.Parent = ReplicatedStorage
			folder = created
		end
	else
		folder = ReplicatedStorage:WaitForChild(FOLDER_NAME)
	end
	return folder :: Instance
end

local function getRemote(name: string, className: string): Instance
	local cached = cache[name]
	if cached then
		return cached
	end
	local parent = getFolder()
	local remote: Instance
	if RunService:IsServer() then
		local existing = parent:FindFirstChild(name)
		if existing and existing.ClassName == className then
			remote = existing
		else
			remote = Instance.new(className)
			remote.Name = name
			remote.Parent = parent
		end
	else
		remote = parent:WaitForChild(name)
	end
	cache[name] = remote
	return remote
end

-- Server only: create every remote before any client can ask for one.
function Net.init()
	assert(RunService:IsServer(), "Net.init is server-only")
	for _, name in EVENTS do
		getRemote(name, "RemoteEvent")
	end
	for _, name in UNRELIABLE do
		getRemote(name, "UnreliableRemoteEvent")
	end
end

function Net.event(name: EventName): RemoteEvent
	return getRemote(name, "RemoteEvent") :: RemoteEvent
end

function Net.unreliable(name: UnreliableName): UnreliableRemoteEvent
	return getRemote(name, "UnreliableRemoteEvent") :: UnreliableRemoteEvent
end

return Net
