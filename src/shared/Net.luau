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
--     [ReviveRobux] ReviveToken also takes ("Credits", ticket, shownPrice, priceVersion) and ("Intent", ticket,
--     sku) (Robux prompt from the panel); extra answers ReviveUsePrice / ReviveKept / ReviveGranted.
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
-- [RoofGnawer] [DragonV2] Encounter dragon, Monastery + Ashwater (docs/blackline/DRAGON_V2.md)
--   DragonAction(action: "Claim" | "ClaimCancel" | "Dismount" | "Skill" | "Flame", skillId: string?, aim: Vector3?)
--     client -> server (rate-limited; server re-checks all). "Flame" = Skill "breath". aim: point or unit dir.
--   DragonControl(position: Vector3, yaw: number)   [unreliable, ~20 Hz; the rider's predicted pose]
--   DragonFx(kind: string, model: Model, a: any?, b: any?)   server -> clients: Telegraph, TelegraphClear, Move,
--     Impact, Breath, Projectile, Burn, Dash, Expose, Roar, SightScan (rider only), Scanned (scanned player
--     only), Snatch; older kinds still sent: "FlameWindup", "Screech". Payloads: DRAGON_V2.md
-- [GadgetsV2] Gadget upgrades (docs/blackline/GADGETS_V2.md, UpgradeSystem)
--   GadgetUpgradeBuy(opId: string, upgradeId: "cloak", tier: number, shownPrice: number, priceVersion: number)
--     client -> server, Credits; answers FlowNotice UpgradeBought / UpgradeError / UpgradePriceChanged
-- [TrapPlants] Deployable trap plants (docs/blackline/TRAP_PLANTS.md)
--   TrapPlantBuy(opId: string, itemId: string, shownPrice: number, priceVersion: number)   client -> server, Credits only
--   TrapPlantDeploy(itemId: string, look: Vector3?)   client -> server (rate-limited; placement checked on the server)
--   TrapPlantHelp()   client -> server, a held player calls their team
--   TrapPlantFx(kind: string, model: Model?, a: any?, b: any?)   server -> clients: "Plant", "Mark" (centres, {warn, radius}),
--     "Burst" (centres, patchSeconds), "Ring" (centre, radius), "Snap" (victim, from), "Break" (at), "Help" (at, name), "Free"
-- [Creatures] Ashwater creatures (docs/blackline/CREATURES.md; kinds in Shared/Encounters/CreatureConfig.Fx)
--   CreatureFx(kind: string, a: any?, b: any?, c: any?, d: any?, e: any?)   server -> clients only (no client input):
--     "OrchidMark"/"OrchidFire" (model, centres, radius, seconds), "MossSwell" (model, seconds),
--     "MossCloud" (model, centre, radius, spread, hold), "StalkBreak" (stalk), "HuskSlam" (model, from, to, width,
--     travel), "HuskCrumble" (model)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

export type EventName =
	"WeaponFire"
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
	-- [GadgetsV2] Ghost Module upgrades (UpgradeSystem / CloakUpgradePanel)
	| "GadgetUpgradeBuy"
	-- [TrapPlants] deployable trap plants (TrapPlantSystem / TrapPlantController)
	| "TrapPlantBuy"
	| "TrapPlantDeploy"
	| "TrapPlantHelp"
	| "TrapPlantFx"
	-- [Creatures] Ashwater creatures (CinderOrchid / ChoirMoss / CloisterHusk systems -> CreatureFxController)
	| "CreatureFx"
export type UnreliableName = "ShotFx" | "AimPitch" | "DroneControl" | "BikeControl" | "DragonControl" -- [RoofGnawer] DragonControl

local EVENTS: { EventName } = {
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
	-- [GadgetsV2]
	"GadgetUpgradeBuy",
	-- [TrapPlants]
	"TrapPlantBuy",
	"TrapPlantDeploy",
	"TrapPlantHelp",
	"TrapPlantFx",
	-- [Creatures]
	"CreatureFx",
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
