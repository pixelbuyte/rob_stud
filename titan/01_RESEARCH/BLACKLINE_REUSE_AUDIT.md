# BLACKLINE reuse audit for PROJECT TITAN (8 x 8 km open world)

Read-only audit of `rob_stud/` on 2026-12-01 (HEAD `690fba7`). Every claim cites a file and line I read. Paths are
relative to `rob_stud/`. Nothing outside `titan/01_RESEARCH/` was changed. Studio, git (write) and Blender were not run.

Context from `git log --oneline -30`: the repo was initialised at `a1ebdb6` ("Checkpoint before BLACKLINE: CROSSWIRE
code, gem maps, brief, references, asset contract"). Since then 20 commits added the weapon framework, gadgets, the
9-module (now 16-module) destruction kit wired into Environment services, player flow (HQ, queue, vote, briefing,
results), DataService, mobile controls, health and XP. Working tree: `AGENTS.md` modified (the Titan lane row),
`titan/`, `blackline/blender/anim/` and `blackline/assets/anim/kinetic_pulse/` untracked.

Things that were stated as facts in the TITAN brief or in memory and that I checked against the repo:

* "Importer rotates 180 degrees": **confirmed** in repo docs (see section 3.3).
* "Upload stall around 24 files": **not written in any primary repo doc**. It appears only in the owner's auto-memory
  (outside the repo) and is repeated second-hand in `docs/blackline/audit/04_maps_blacksite_common.md:147` and
  `docs/blackline/audit/05_maps_frostline_d09_canal.md:145` ("owner memory: about 24 files"). The repo's own
  `blackline/import_staging/batch1..4` folders (21, 1, 5, 1 files) are consistent with that workaround.
* `CLAUDE.md` still mentions `BlasterSystem` and `BlasterSystem.npcFire`. That module no longer exists:
  `grep BlasterSystem src` finds nothing; `src/server/Systems/WeaponSystem.luau:1-2` "replaces the CROSSWIRE single
  pulse blaster", and `npcFire` is `WeaponSystem.luau:525`.

---

## 1. Project facts

### 1.1 Rojo containers and ownership

| Container | Source | Owner |
|---|---|---|
| `ReplicatedStorage.CrosswireShared` | `src/shared` | Rojo / sync (`default.project.json:7-8`) |
| `ServerScriptService.CrosswireServer` | `src/server` | Rojo / sync (`default.project.json:13-14`) |
| `StarterPlayer.StarterPlayerScripts.CrosswireClient` | `src/client` | Rojo / sync (`default.project.json:21-22`) |
| `Workspace.FloodlineStation`, `Lighting`, `ServerStorage.CrosswireKit` | Studio | Studio-owned, survive a sync (`README.md:34`) |
| `ServerStorage.CrosswireArenas.<Blacksite/Frostline/District09/CanalWard>` | Studio (imported meshes) | Studio-owned (`README.md:98-103`) |
| `ReplicatedStorage.BlacklineAssets.<Weapons/Melee/Gadgets/Destruction/HQ/VFX>` | Studio import of GLBs | Studio-owned (`docs/blackline/ITEM_BUILD_GUIDE.md:183-186`, `src/shared/Environment/EnvConfig.luau:221-223`) |
| `Workspace.BlacklineHQ` | built at runtime by `src/server/Map/HQBuilder.luau` | code, "centre at about (0, 600, 0)" (`docs/blackline/FLOW_SPEC.md:161`) |

Rojo itself is pinned (`rokit.toml`, rojo 7.4.4 per `docs/blackline/audit/03_architecture_tools.md:30`) but the
working path is `tools/studio/sync.mjs` (`AGENTS.md:46`).

### 1.2 Lifecycle pattern

* One server Script: `src/server/init.server.luau`. `Net.init()` first (`:7-8`), then `Environment.init()` (`:23-24`),
  then a fixed `ORDER` of 23 systems (`:27`): all `require` (`:30-34`), all `init()` (`:36-41`), all `start()` in
  `task.spawn` (`:43-48`), then `Environment.start()` (`:50`) and the weapon -> environment damage hook (`:52-54`).
* One LocalScript: `src/client/init.client.luau`. Waits for `CrosswireShared`, `CrosswireNet`, `CrosswireState`
  (`:7-9`), then the same two-phase pattern over 16 controllers (`:12-29`).
* Rules: `--!strict` everywhere, `init()` never yields, tuning only in config modules, the server owns every result,
  remotes are declared once (`AGENTS.md:36-46`, `docs/blackline/FLOW_SPEC.md:13-18`).
* Replicated state: attributes on `ReplicatedStorage.CrosswireState` via `src/shared/State.luau` (typed key union
  `:10-40+`). Remotes: `src/shared/Net.luau:154-170` (RemoteEvent and UnreliableRemoteEvent); the Environment lane has
  its own `src/shared/Environment/EnvNet.luau` (server -> client only, `:4-6`).

### 1.3 Units, axes, origins

| Convention | Value | Source |
|---|---|---|
| Metres to studs | `Config.Scale.StudsPerMeter = 3.57` ("a stud is 0.28 m"), used for anything specified in metres (melee radii, dashes) | `src/shared/Config.luau:207-210`; `docs/blackline/ITEM_BUILD_GUIDE.md:20` |
| Blender unit (all kits and items) | 1 BU = 1 stud, Z up | `docs/blackline/ASSET_CONTRACT.md:34`; gem READMEs (`gem_1.0/blacksite/README.md:18,65`; `gem_1.0/district09/README.md:49`; `gem_1.0/frostline/README.md:58`) |
| Front | Blender -Y | `ASSET_CONTRACT.md:35`; `gem_1.0/blacksite/README.md:67` |
| Origin, items | the Grip socket | `ASSET_CONTRACT.md:39-42` |
| Origin, kit / map modules | bottom-centre; named exceptions `eave`, `top`, `mount`, `center`, `ground` | `gem_1.0/blacksite/README.md:67-72`; destruction kit `origin` field (e.g. `src/shared/Environment/Kit/ceiling_lamp.luau:9` "ceiling mount, z = 0 is the ceiling plane") |
| Blender -> Roblox axes (actual importer) | `(x, y, z)` -> `(-x, z, y)` | `ASSET_CONTRACT.md:37`; `ITEM_BUILD_GUIDE.md:27`; `src/shared/Environment/rig_to_luau.mjs:9-11,28-29` |
| Blender -> Roblox axes (as written in the gem docs) | `(x, y, z)` -> `(x, z, -y)` | `gem_1.0/blacksite/README.md:65-66`; `gem_1.0/frostline/docs/ROBLOX_IMPORT.md:59-60`; `gem_1.0/district09/docs/ROBLOX_IMPORT.md:33`; `gem_1.0/canalward/docs/ROBLOX_IMPORT.md:30` |
| GLB export | `export_yup=True, export_apply=True, use_selection=True`, no cameras/lights/animations | `gem_1.0/common/gemkit/core.py:523-526`; `blackline/blender/destruction/dst_lib.py:978-981`; `blackline/blender/weapons/wpn_lib.py:1476-1479` |
| Per-mesh triangle cap | 20,000 (Roblox limit as the repo states it) | `ASSET_CONTRACT.md:96`; `gem_1.0/district09/docs/ROBLOX_IMPORT.md:77`; `gem_1.0/canalward/docs/ROBLOX_IMPORT.md:84` |

The two axis statements differ by exactly a 180-degree turn about Y; section 3.3 explains why that matters.

What 3.57 studs/m implies for TITAN: 8,000 m = **28,560 studs** per side (14,280 studs from a centred origin). Note
the metre in `Config.Scale` fits the architecture (door 7.5 studs = 2.1 m, storey 11-12 studs = 3.1-3.4 m) but not
the avatar: the R15 character is about 5.2 studs = 1.46 m at that ratio. The Frostline import guide says a wrong
unit shows up as "3.57x off" (`gem_1.0/frostline/docs/ROBLOX_IMPORT.md:23`), while the District 09 guide says "3.28x"
(`gem_1.0/district09/docs/ROBLOX_IMPORT.md:30`); one of them is wrong and the importer's metre factor should be
measured once before TITAN relies on "1 BU = 1 m, import as metres".

### 1.4 R15 dimensions (measured in Studio, `blackline/assets/anim/r15_dims.json`)

* Source: `Players:CreateHumanoidModelFromDescription(HumanoidDescription.new(), R15)`, dumped 2026-11-29 (line 1).
* `hipHeight` 2.192 (line 1). HumanoidRootPart 2 x 2 x 1 (line 23). Head 1.159 x 1.182 x 1.161 at +1.586 from the
  root (line 26). Feet 1.009 x 0.312 x 1.001 at -2.850 (lines 37-38).
* Derived total height: head top 2.177 minus foot bottom -3.006 = **5.18 studs** (matches "about 5.2 studs",
  `ASSET_CONTRACT.md:43`; "Character 5.2 studs", `gem_1.0/blacksite/README.md:18`). Arms are about 1 stud thick.
* Motor6D C0/C1 for every joint are in the same file (lines 4-20), used by `blackline/blender/anim/anim_lib.py:1-30`.

### 1.5 Architectural sizes used by existing kits (studs)

| Element | Value | Source |
|---|---|---|
| Door opening | 4 x 7.5 (all four gem maps) | `gem_1.0/blacksite/README.md:18`; `gem_1.0/district09/README.md:51`; `gem_1.0/frostline/docs/design_breakdown.md:3` |
| Destructible door kit `door_wood` | frame 4.6 x 7.82 x 1.12, leaf 3.92 x 7.46, hinge at x -1.98, opens 100 degrees | `src/shared/Environment/Kit/door_wood.luau:13-16,39,86` |
| Double door | 8 x 7.5 | `gem_1.0/frostline/docs/design_breakdown.md:37` |
| Window | D09 4 x 6 openings; destructible `window_glass` 6.3 x 4 (MapPlacer assumes 6 x 4) | `gem_1.0/district09/README.md:51`; `src/shared/Environment/Kit/window_glass.luau:13-14`; `src/server/Environment/MapPlacer.luau:51` |
| Storey | Blacksite admin 11; D09 ground 13, upper 11; Frostline 12 (10 clear + 2 slab/parapet) | `gem_1.0/blacksite/README.md:18,79`; `gem_1.0/district09/README.md:51`; `gem_1.0/frostline/docs/design_breakdown.md:3` |
| Ceiling / room | destructible test room shell 42 x 42, height 12 (bounds -1..12); destructible wall 8 wide x 11 high | `src/shared/Environment/Kit/test_room_shell.luau:13-14`; `src/shared/Environment/Kit/wall_concrete.luau:13-14` |
| Wall module | 8 x 12 x 1 (Frostline, Floodline WallPanel); bay grids 16 (warehouse), 12 (admin), 8 (D09, Frostline) | `gem_1.0/frostline/README.md:59`; `README.md:198`; `gem_1.0/blacksite/README.md:77-81`; `gem_1.0/district09/README.md:51` |
| Stairs | Frostline rise 0.5 / run 1.0, 4-6 wide; `stair_4` 4 x 8 x 4; Blacksite `SteelStair` rise 6.6; dock steps 6 x 0.67 | `gem_1.0/frostline/docs/design_breakdown.md:51,68`; `gem_1.0/blacksite/docs/KIT.md:51`; `gem_1.0/blacksite/README.md:121` |
| Plinth / floor levels | Frostline plinth 4; Blacksite warehouse floor/dock at 4, eave 22 | `gem_1.0/frostline/docs/design_breakdown.md:23`; `gem_1.0/blacksite/README.md:18` |
| Roads | 24 wide, 16-long straights, radius-28 curves | `gem_1.0/blacksite/README.md:81` |
| Railing | 8 x 0.3 x 3.5 (Frostline), 8 x 3.5 x 0.5 (Floodline) | `gem_1.0/frostline/docs/design_breakdown.md:70`; `README.md:198` |
| Interaction reach | 9 studs | `src/shared/Environment/EnvConfig.luau:38` |

---

## 2. Systems and their TITAN reuse status

Legend: **As-is** = usable unchanged in a TITAN place; **Adapt** = keep the design, change scale assumptions;
**N/A** = arena- or mode-specific.

| System | Path | What it does | TITAN | Notes |
|---|---|---|---|---|
| Destructible kit data (EnvKit) | `src/shared/Environment/EnvKit.luau` | Typed kit schema (parts, states, collision boxes, debris, sockets, hinge, toggle, light, explosion, valve, electrical, cover) `:9-63`; mesh template lookup `:99-124`; cumulative durability -> state `:126-159` | **As-is** | The best data contract in the repo. Templates live in `ReplicatedStorage` (`:103-112`), so every client downloads every kit template; fine for 16 kits, review for hundreds. |
| Kit modules (16) | `src/shared/Environment/Kit/*.luau`, `Kit/Index.luau` | Generated from `rig.json`; walls (concrete/brick/plaster, 4 states), glass, door, chair, desk, crate, switch, lamp, room shell, barrel, gas cylinder, fuse box, shelving, jersey barrier | **As-is** | Door kit = the reference for TITAN doors (`door_wood.luau:1-87`). Interior furnishing set is small; TITAN needs many more kits. |
| Damage states / DestructionService | `src/server/Environment/DestructionService.luau` | Durability, state swap of visual + collision in one server step, protected volumes, eviction on restore | **Adapt** | Protected-volume test scans every tagged part per check (`:66-77`); state change broadcasts `EnvFx` to **all** clients with a Model reference (`:278`), which is nil on clients that streamed it out. |
| Interaction types | `src/server/Environment/InteractionService.luau` | Doors (Open/OpenSign/OpenAt, occupancy-safe close), switches, drawers, alarms through server ProximityPrompts, cooldowns, optional match gate (`:1-9`) | **Adapt** | Right model for an open world (no client->server remote, `EnvNet.luau:4-6`). Prompts "do not operate" when streamed out (`docs/blackline/audit/07_docs_destruction.md:53`), so prompts must live in the same Atomic model as the door (already the case). |
| Rolling doors | `src/server/Environment/RollingDoorService.luau` | Part-built roll-up doors, prompts both sides, occupancy-safe; sets `ModelStreamingMode = Atomic` (`:221`) | **As-is** | Garage/warehouse doors. |
| Electrical / hazards | `ElectricalService.luau`, `HazardService.luau` | Switch groups, flicker, emergency light; barrels (chain, fire), gas vents, fuse boxes, shelf props | **As-is** | Group ids are free strings; works per building. |
| Physics props | `src/server/Environment/PhysicsPropService.luau` | Awake budget, velocity clamps, sleep/anchor, collision groups | **Adapt** | `MaxAwake = 20` per **server** (`EnvConfig.luau:53`); a 64 km2 server needs per-region budgets. Heartbeat step over awake props (`:267`) is fine. |
| Reset | `src/server/Environment/EnvironmentResetService.luau` | Full in-place restore of everything (`:23-31`) | **Adapt** | Match-end semantics. An open world needs per-building/per-chunk timed restore, never a global reset. |
| KitBuilder | `src/server/Environment/KitBuilder.luau` | Kit data + meshes (or box proxies) -> live Model with Root, Hinge, Visual, Collision, Sockets (`:1-15`); sets `ModelStreamingMode = Atomic` (`:260`) | **Adapt** | Builds every state's visual for every instance (states are hidden, not streamed), so instance count multiplies by states. Good for hundreds, costly for tens of thousands. |
| MapPlacer + map data | `src/server/Environment/MapPlacer.luau`, `src/shared/Environment/Maps/{Blacksite,District09,Frostline}.luau` | Per-arena placement of destructibles, rolling doors, glazed partitions, doorways into `<Arena>.EnvMap` (`:144-179`), `LayoutOrigin` offset (`:36-39`), validation (kits exist, overlap, bounds, spawn clearance) `:269-366` | **Adapt** | Format is reusable (section 4). Placement runs at match start for the whole arena; validation is O(n^2) pairwise (`:309-317`). TITAN needs chunk-indexed data and per-chunk validation. |
| Environment client FX | `src/client/Environment/{EnvClient,HazardFx,SurfaceImpact}.luau` | Debris, shards, door swings, lamp flicker, impacts; quality presets Low..Ultra with `effectDistance` 90-260 studs (`EnvConfig.luau:99-110`) | **As-is** | `setInteractKey` scans `Workspace:GetDescendants()` (`EnvClient.luau:348`); harmless now, slow in a large world (use tags). |
| Env dev harness | `src/server/Environment/EnvDev.luau` | `buildTestRoom`, `selfTest` (13/13 per `TASKS.md:106`), `mapTest` | **As-is** | Pattern for a TITAN validation-district self-test. |
| ArenaSystem (map rotation) | `src/server/Systems/ArenaSystem.luau` | Moves one arena Model from `ServerStorage.CrosswireArenas` into Workspace and parks the last (`:166-176`); arena contract: `Spawns`, `ArenaLighting`, `DisplayName`, `Mode`, `SpectatorView` (`:8-21`) | **N/A** (concept reusable) | Whole-map swap cannot work for a 64 km2 world; TITAN is one persistent map. The arena attribute contract is worth copying for districts. |
| ArenaLighting | `ArenaSystem.luau:38-52,98-118` | Copies Lighting attributes + effect children (Atmosphere, ColorCorrection, Bloom, Sky, SunRays, DoF, Blur) into `Lighting` on activation | **Adapt** | Format is good for district "atmosphere presets"; applying them must become client-side, per player position, not a global server swap. |
| MapSystem / combatants | `src/server/Systems/MapSystem.luau` | Requires the Floodline map pieces or errors (`:36-50,73-94`); `geometryParams` (`:118-130`); `combatants()` = all player characters + bots (`:134-149`); `inBounds` uses Floodline's `Layout` (`:111-114`) | **Adapt** | `combatants()` is a full list, called per bot per tick (`BotSystem.luau:345`), by CoreSystem (`:216`), HazardDamageSystem (`:57`), MeleeAbilitySystem (`:236`). Needs a spatial index at TITAN player counts. Hard dependency on Floodline refs must be removed for a TITAN-only place. |
| Server-authoritative shooting | `src/server/Systems/WeaponSystem.luau` (+ `src/shared/Weapons/Registry.luau`, `Spread.luau`) | Event cap, type/finite checks, origin within `MaxOriginOffset` 6 studs of the server head with a clear segment, slot/equip/ammo checks, token bucket; one server raycast per bullet; lag-tolerant claim check (`:1-40`) | **As-is** (core) / **Adapt** (range, params) | `Config.Blaster.Range = 420` studs = 118 m (`Config.luau:74`); open-world sniping needs longer ranges per weapon. `shotParams` rebuilds the exclude list per shot by iterating all players and bots (`:299-325`). Client hit claims only see streamed-in parts. |
| Weapons / items framework | `src/shared/Weapons/*`, `RigBuilder.luau`, `RigData/*` | Data-driven registry, procedural viewmodel, IK third person, rig.json-driven | **As-is** | 9 guns, 7 melee, 7 gadgets already have RigData. |
| Movement | `src/client/Controllers/InputController.luau:103-125`; `Config.Movement` (`Config.luau:124-129`); `Config.CombatCore` crouch (`:132-136`) | Sprint (key/pad/touch/auto-sprint stick), aim slow, crouch (camera drop + hip lower). WalkSpeed is set on the client (`WeaponController.luau:783`) | **Adapt** | No slide, vault, mantle, prone, ladder or swim (grep finds only weapon "slide" parts). Server speed checks exist only for the Core carrier (`Config.luau:172-175`). Traversal for a city world is new work. |
| Vehicles | `gem_1.0/car/roblox/src/server/{CarBuilder,FreeDrive.server}.luau`, `gem_1.0/car/scripts/build_car.py` | Separate "GemFreeDrive" prototype place: HingeConstraint drive, servo steering, VehicleSeat, self-righting, Blender skin swap (`CarBuilder.luau:1-10`) | **Adapt** | Not in the game. The only vehicle code in the repo; a starting point for TITAN vehicles (needs server-authority/network-ownership design). |
| Interaction / prompt UX | `InteractionService.luau`, `src/client/Controllers/HQPromptHelper.luau:1-18` | Server ProximityPrompts; client-side facing check that enables only the prompt you face | **As-is** | Good pattern for dense interiors with many prompts. |
| SkinBinder / KitCheck | `src/server/Map/SkinBinder.luau:1-25`, `src/server/Map/KitCheck.luau` | Dresses gameplay Parts that carry `Skin` with Blender meshes (Tile/Grid/Fit); meshes are non-colliding, `CanQuery = false` | **Adapt** | The "parts are collision, meshes are skin" rule is the right TITAN rule. Runtime binding over a whole world is not; bake skins in Studio instead. |
| Floodline graybox | `src/server/Map/FloodlineGraybox.luau`, `Layout.luau`, `Lighting.luau` | Code-built arena + lighting | **N/A** | Example of a repeatable Studio-parts generator only. |
| Config patterns | `src/shared/Config.luau` | All tuning in typed tables (`Config.Match`, `Movement`, `Bots`, `Kit.Roles`, `Controls`), server re-checks everything (`:1-4`) | **As-is** (pattern) | Add `Config.World` (or a TITAN config module) rather than inline constants. `Config.Arenas`/`Vote`/`Maps` are arena-only (`:25-63`). |
| DataStore / progression | `src/server/Systems/DataService.luau`, `LeaderboardService.luau`, `src/shared/Progression.luau`, `RewardSystem`, `ShopSystem`, `StatsSystem` | Versioned profile `BlacklineProfile_v1` (`:1-3`), pcall + backoff, volatile flag, debounced saves, BindToClose (`:14-24,626`), migrations to v2 (`:216-237`); OrderedDataStore leaderboards | **As-is** (+ extend) | No cross-server session lock (`DataService.luau:22-23`): fine for one place, a risk once players teleport between lobby and world. No TeleportService/MemoryStore/MessagingService anywhere in `src` (grep). |
| HUD | `src/client/Controllers/HudController.luau:1-16` | Score plate, clock, ammo, health, kill feed, damage direction, Core/deposit BillboardGui markers (`:114-115`) | **Adapt** | No minimap, compass or waypoint system (grep). Match HUD assumes a scored two-team match. |
| Mobile / touch layout | `src/client/Controllers/ControlsController.luau:1-35`, `Config.Controls` (`Config.luau:350-460`) | Own joystick with SPRINT, FIRE pad that also turns the camera, AIM/RELOAD/JUMP/CROUCH/MELEE, quickbar; verified on phone emulators (`TASKS.md:124-139`) | **As-is** | Add map/interact buttons later. Mobile quality preset is `Low` for env FX (`EnvConfig.luau:110`). |
| Bots | `src/server/Systems/BotSystem.luau` | Server R15 bots, 10 Hz brain, LOS + reaction + aim error, PathfindingService (`AgentRadius = 2`, `:92`), Floodline `HOLDS` (`:100`), Core branches (`:218,448,537`), roster poll every 1 s (`:885`) | **Adapt** | Fill-to-4v4 logic and Floodline holds are N/A. Perception and pathing are reusable for AI enemies, but per-bot O(players) raycasts and runtime paths over a 28k-stud map need budgets and PathfindingModifiers/Links. |
| Dev commands | `src/server/Systems/DevCommands.luau:1-30` | Studio-only `/cw*` chat and `ServerStorage.CrosswireDev:Invoke` | **As-is** (pattern) | Add `/tt*` teleports to districts/chunks for TITAN testing. |
| Session / flow / HQ | `SessionSystem.luau`, `VoteSystem`, `MatchSystem`, `FlowController`, `HQBuilder.luau` | Opening -> HQ -> queue -> vote -> briefing -> match -> results (`FLOW_SPEC.md:25-73`) | **N/A** for the world itself | Already partly streaming-aware: `streamArena` uses `RequestStreamAroundAsync` (`SessionSystem.luau:317-337`); HQ is `ModelStreamingMode.Persistent` (`HQBuilder.luau:1262-1265`). TITAN entry is most likely a teleport from HQ to a separate place. |
| Gadgets | `src/server/Systems/GadgetSystem.luau` | Recon Drone (bounds-checked flight), Breaching Charge -> `Environment.applyDamage` | **Adapt** | Drone bounds = Floodline `Layout` or the whole arena bounding box (`:186-200`); in a world that box is the whole map. |
| PropSystem | `src/server/Systems/PropSystem.luau:1-18` | Seeded procedural crate/desk placement per match by raycasting the arena | **N/A** | Whole-arena bounding box scan each match (`:885-895`). |
| `sync.mjs` | `tools/studio/sync.mjs` | Pushes `src/` into an open Studio via Studio's MCP `execute_luau`; destroys and rebuilds each container (`:38-58,81-84`); `--no-streaming` (`:85-87`), `--bake` (`:88-90`); refuses unless Edit mode (`:77-80`) | **As-is** | Main session only. Large generated data modules (thousands of placements) go through one `execute_luau` per container; size limit unknown (`audit/03_architecture_tools.md:113`). |
| Studio MCP client | `tools/studio/mcp.mjs:1-83` | Finds newest `StudioMCP.exe`, JSON-RPC over stdio | **As-is** | Same tool can drive a TITAN validation test harness (proposed in `audit/03:158-164`). |
| kit-proxies / glb-bounds | `tools/studio/kit-proxies.mjs:1-32`, `tools/lib/glb-bounds.mjs:1-41` | Box stand-ins from real GLB bounds; reads GLB JSON chunk without Blender | **As-is** | Lets TITAN test streaming/collision layouts before any mesh upload. |
| rig converters | `tools/blackline/rig2luau.mjs`, `src/shared/Environment/rig_to_luau.mjs` | `rig.json` -> Luau data with the axis map `P = (-x, z, y)` (`rig_to_luau.mjs:28-29`) | **As-is** | Template for a `world_*.json` -> Luau chunk-data converter. |
| `build-place.mjs` | `tools/build-place.mjs` | Rojo-free `.rbxlx` writer (scripts only) | **As-is** | Never opened in Studio (`README.md:255`). |
| gem_1.0 pipeline | `gem_1.0/common/gemkit/{core,materials,texgen,render}.py`, `gem_1.0/common/roblox/GemMapBuilder.luau`, per-map `scripts/` and placers | Deterministic Blender kits + layout exports + Studio assembler (section 3) | **Adapt** | Kit API, `_Collision` mesh convention, pivot-from-bounds and layout export are reusable. Only Blacksite uses gemkit; D09/Canal Ward use `d09_lib.py`, Frostline `fl_lib.py` (`audit/04:55`). |
| Canal Ward weather | `gem_1.0/canalward/tools/roblox/Weather*.luau` | Rain, splashes, drips within 90 studs, lightning sync, roof occlusion (`gem_1.0/canalward/docs/ROBLOX_IMPORT.md:34-80`) | **Adapt** | Not in the game; a good base for TITAN weather (already distance-limited). |
| Blender generator conventions | `blackline/blender/<lane>/`, `docs/blackline/ASSET_CONTRACT.md` | Headless Blender 5.2, `--factory-startup`, never `read_factory_settings` (`ASSET_CONTRACT.md:23-30`); one object per state; collision is data (oriented boxes in rig.json, `dst_lib.py:7-8`); one material per object with a shared atlas (`dst_lib.py:9-10`); seeded RNG (`dst_lib.py:11`); export -> re-import -> verify, exit non-zero (`ASSET_CONTRACT.md:183-196`); Cycles CPU QC renders | **As-is** | No LOD anywhere: `grep -i lod` over every generator finds nothing. Map kits use `<Module>_<Material>` + `<Module>_Collision` (`gem_1.0/blacksite/README.md:73-76`). |
| Asset contract | `docs/blackline/ASSET_CONTRACT.md` | Folders, units, pivots, sockets, rig.json, tri budgets (rifle 4k ... destruction 3k per state, `:83-96`), textures 1024/512 embedded (`:172-173`), 12-step tracker (`:213-219`) | **As-is** for items / **Extend** for world | Has no rules for buildings, terrain, chunks, LOD, or texture sharing across thousands of modules. |

---

## 3. The asset pipeline today

### 3.1 Map pipeline (gem_1.0 arenas)

1. **Generate in Blender (headless).** e.g.
   `blender.exe --background --python-exit-code 1 --python gem_1.0/blacksite/scripts/build_blacksite.py -- --skip-textures`
   (`gem_1.0/blacksite/README.md:40-41`). Outputs: `blend/<map>.blend`, per-module GLBs
   (`export/modules/*.glb` or `exports/kit/*.glb`), category/group GLBs, textures, and a layout module
   (`export/BlacksiteLayout.luau` + `blacksite_layout.json`; `exports/roblox/FrostlinePlacements.luau`;
   `exports/roblox/D09Layout.luau`; `exports/roblox/CWLayout.luau`). Layout QC (interpenetration) runs every build
   (`gem_1.0/blacksite/README.md:46-48`). Over-20k meshes are split into `_c0, _c1` (`gem_1.0/district09/docs/ROBLOX_IMPORT.md:77`).
2. **Verify headless.** `verify_blacksite.py` re-imports every GLB: names, one material per mesh, triangle budget,
   UVs, bounds (`gem_1.0/blacksite/README.md:56-61`). D09: `verify_and_compare.py`.
3. **Scale check one module in Studio** (File > Import 3D, Scale Unit = Stud, compare with an 8 x 12 x 1 Part)
   (`gem_1.0/frostline/docs/ROBLOX_IMPORT.md:19-23`; `gem_1.0/district09/docs/ROBLOX_IMPORT.md:27-30`).
4. **Import the kit** in a separate place, importer preset "GemMap": Anchored on, Insert Using Scene Position on,
   Stud, Merge Meshes off (`docs/blackline/ITEM_BUILD_GUIDE.md:183`; `gem_1.0/blacksite/README.md:92-100`). Importing
   uploads every mesh and texture to the account (`gem_1.0/blacksite/README.md:89-90`).
5. **Undo the importer's 180-degree turn** on kit templates (owner memory; not encoded in any repo script, see 3.3).
6. **Assemble** from the layout module: `GemMapBuilder.build(kit, layout)` sets each module's pivot from its imported
   AABB minus `boundsMin` (`GemMapBuilder.luau:112-126`), clones and pivots every placement
   (`GemMapBuilder.luau:241,277-278`), sets `_Collision` meshes invisible/colliding/queryable and visuals
   non-colliding, `CanQuery = false`, Box fidelity (`:127-185`). Frostline and D09 use their own placers
   (`gem_1.0/frostline/roblox/FrostlinePlacer.server.luau:24,83-87`; `gem_1.0/district09/tools/roblox/D09Place.server.luau:50-52`).
7. **Collision fix-ups** by command bar (`gem_1.0/district09/docs/ROBLOX_IMPORT.md:34-49`); terrain/road meshes need
   PreciseConvexDecomposition (`gem_1.0/frostline/docs/ROBLOX_IMPORT.md:33-35`; `gem_1.0/canalward/docs/ROBLOX_IMPORT.md:31-32`).
8. **Lighting**: preset via `GemMapBuilder.applyLighting` (`:305`) or per-map values; `Lighting.Technology = Future`
   must be set by hand (`README.md:74`; `gem_1.0/canalward/docs/ROBLOX_IMPORT.md:63`).
9. **Save the per-map place** (`gem_1.0/<map>/roblox/<Map>.rbxl`), then copy into the game place under
   `ServerStorage.CrosswireArenas` and add `Spawns`, `ArenaLighting`, `DisplayName`, `Mode`, `Bounds`
   (`README.md:100-104`). Canal Ward was imported straight into the game (`README.md:103`).
10. **Environment pass (code)**: write `src/shared/Environment/Maps/<Arena>.luau`; `MatchSystem.setupArena` calls
    `Environment.placeForArena` every match (`src/server/Systems/MatchSystem.luau:176-192`); check with
    `EnvDev.mapTest` / `MapPlacer.validate`.

### 3.2 Item / destruction pipeline (BLACKLINE lanes)

1. Lane generator: e.g. `blender.exe --background --factory-startup --python-exit-code 1 --python
   blackline/blender/destruction/build_destruction.py -- [--only id,id]` (`build_destruction.py:1-8`). Writes
   `blackline/assets/<category>/<id>/{<id>.blend, <id>.glb, <id>.rig.json, TRACKER.md}` and QC renders
   (`ASSET_CONTRACT.md:9-18`), re-imports and verifies, raises on failure (`dst_lib.py:12-13`).
2. Convert data: `node src/shared/Environment/rig_to_luau.mjs` -> `src/shared/Environment/Kit/<id>.luau` +
   `Kit/Index.luau` (`rig_to_luau.mjs:1-12`); weapons/gear: `node tools/blackline/rig2luau.mjs` ->
   `src/shared/Weapons/RigData/<id>.luau` (`rig2luau.mjs:1-6`).
3. Stage GLBs in small flat batches (`blackline/import_staging/batch1` 21 files, `batch3` 5, `vfx` 17; folder is
   git-ignored, `.gitignore:27`).
4. Studio File > Import, type the path, rename "Scene" to the id, GemMap preset, move to
   `ReplicatedStorage.BlacklineAssets.<Category>.<id>`, set attribute `BlacklineAxes = "raw"`
   (`ITEM_BUILD_GUIDE.md:178-191`).
5. `node tools/studio/sync.mjs --studio <id>` to push code (`AGENTS.md:46`), then play-test (`/cwenv`, EnvDev
   self-test 13/13, `TASKS.md:106`).

The Floodline station kit is a third, older variant: `tools/blender/build_station_kit.py` -> `assets/kit/*.glb` +
`kit_manifest.json`, imported into `ServerStorage.CrosswireKit` and bound at runtime by SkinBinder (`README.md:176-221`).

### 3.3 Known problems (confirmed from the repo unless marked)

| Problem | Evidence |
|---|---|
| **Importer lands assets turned 180 degrees about Y** relative to the glTF axis mapping the gem docs assume. The item lane bakes the real mapping `(-x, z, y)` into its contract and code; the gem docs still say `(x, z, -y)`. | Contract: `ASSET_CONTRACT.md:37`, `ITEM_BUILD_GUIDE.md:27,188-189` ("treats `fixed` as a template that was turned back 180 degrees"), AR-47 tracker "raw axes (-x, z, y)" (`blackline/assets/weapons/ar47_vandal/TRACKER.md:1`). Gem docs: `gem_1.0/blacksite/README.md:65-66`, `gem_1.0/frostline/docs/ROBLOX_IMPORT.md:59-60`. The gem placers rotate with `CFrame.Angles(0, rad(rotY), 0)` and do not undo the turn (`FrostlinePlacer.server.luau:87`, `GemMapBuilder.luau:278`); the fix was a manual `PivotTo` in Studio (owner memory, not in the repo). |
| **Upload stall at about 24 files** (cured by restarting Studio; batches of about 14 because the file dialog caps at about 255 characters). | Owner auto-memory only; repo mentions are second-hand (`audit/04:147`, `audit/05:145`); staging batches of <= 21 files are consistent. |
| Headless upload is blocked: Open Cloud upload through Studio MCP needs a folder approved in Studio's MCP permissions, not yet approved. | Owner memory (not in repo). Every repo import is GUI-driven (`ITEM_BUILD_GUIDE.md:180-183`). |
| `CollisionFidelity` set by script does not recompute collision (owner memory: only `AssetService:CreateMeshPartAsync` + `ApplyMesh` does). `GemMapBuilder` sets it by script. | `GemMapBuilder.luau:137-139,148-150`. If the memory is right these lines are no-ops. |
| Textures embedded in every GLB; Blacksite module exports were 825 MB, category GLBs 30-44 MB each. | `audit/04_maps_blacksite_common.md:52,141`; `ASSET_CONTRACT.md:172-173` (embedded textures for items). |
| No uploaded-asset id registry in the repo; mesh ids live only in the cloud place, UI ids in `Config.luau:372-458`. | `audit/03_architecture_tools.md:89`; no `assets/registry.json` exists. |
| The game place is the only copy of the assembled arenas and imports. | `README.md:103`; `audit/03:97,208`. |
| Doc inconsistency on the metres factor (3.57x vs 3.28x). | `gem_1.0/frostline/docs/ROBLOX_IMPORT.md:23` vs `gem_1.0/district09/docs/ROBLOX_IMPORT.md:30`. |
| Three separate Blender helper libraries for maps (gemkit, d09_lib, fl_lib); `box_project_uvs` duplicated three times. | `audit/04:55`. |
| No LOD, no impostors, no distance-based mesh variants in any generator. | `grep -i lod` over `blackline/blender`, `gem_1.0/*/scripts`, `gem_1.0/common`, `tools/blender` finds no LOD code. |

### 3.4 What must change for a 64 km2 world

* **Streaming on, by design.** Today `StreamingEnabled = false` is the documented setting (`README.md:73`,
  `tools/studio/sync.mjs:8,85-87`); the live place's current value is unknown (code handles both:
  `SessionSystem.luau:321`). TITAN needs streaming from day one, with `ModelStreamingMode` chosen per model type:
  Atomic for every interactive module (already done in `KitBuilder.luau:260`, `RollingDoorService.luau:221`),
  Persistent only for tiny global anchors (HQ is already Persistent, `HQBuilder.luau:1264`). Exact streaming radii,
  memory and LOD options (for example model-level streaming meshes) must come from the Roblox constraints research,
  not from this codebase.
* **Chunk Models, not one arena Model.** Replace "one Model moved into Workspace" (`ArenaSystem.luau:166-176`) with a
  fixed grid of chunk Models that never move, each holding its districts' static geometry, built once at authoring
  time (baked into the place), never at runtime per match (`MapPlacer.place` / `PropSystem.populate` style).
* **Kit route over merged route.** D09's own guide calls the kit route "best for memory": each module uploaded once and
  reused about 1,950 times (`gem_1.0/district09/docs/ROBLOX_IMPORT.md:21`). TITAN must be kit-instanced everywhere
  except terrain and hero landmarks.
* **Mesh and texture budgets.** Keep the per-mesh 20k cap and the per-module budgets, add per-chunk triangle,
  instance and unique-asset budgets, and stop embedding textures in every GLB (shared atlases or material variants
  bound in Studio, as `GemMapBuilder.applyTextures` already allows, `:83-108`).
* **Collision as data or boxes.** Prefer the destruction lane's rule "collision is data, not mesh" (`dst_lib.py:7-8`)
  and box `_Collision` meshes; reserve PreciseConvexDecomposition for terrain/roads, applied with the method that
  actually recomputes it.
* **Automated, resumable upload.** The GUI importer with 14-file batches cannot carry thousands of modules. Get the
  Open Cloud upload path approved, and keep an asset-id registry (`<module> -> meshId/textureId`) in the repo.
* **Coordinates.** 28,560 studs per side at 3.57 studs/m; decide origin and whether the world sits at the HQ's
  height band (HQ is at about y 600, `FLOW_SPEC.md:161`). Float precision far from the origin is for the research
  lane to confirm.

---

## 4. Data formats worth copying for TITAN world data

### 4.1 Map placement format (Environment lane)

`src/shared/Environment/Maps/Blacksite.luau:18,40-48,59-60` (types at `:18-37`, file `:1-70`):

```lua
export type Placement = { id: string, kit: string, pos: Vector3, rotY: number, group: string? }
...
	arenaId = "Blacksite",
	-- inside the perimeter fence; nothing may be placed outside
	boundsMin = Vector3.new(-160, -2, -144),
	boundsMax = Vector3.new(160, 60, 144),
	spawnClearance = 8, -- studs kept clear around every SpawnLocation in <Arena>.Spawns

	destructibles = {
		-- W1 (furnished warehouse): cross wall between the generator line and the pipe debris, mid-hall
		{ id = "W1_Partition", kit = "wall_concrete", pos = Vector3.new(-122, 4, 60), rotY = 0 },
	...
	rollingDoors = {
		{ id = "W3_DockDoor", pos = Vector3.new(-46, 0, -86), rotY = 0, width = 10, sill = 4, top = 16, curtainZ = -1.15 },
```

Why copy it: stable string ids (needed for persistence and reset), kit reference by id, layout space + a `LayoutOrigin`
CFrame on the parent (`MapPlacer.luau:36-39`) so a district can move without editing data, explicit bounds and spawn
clearance that a validator checks (`MapPlacer.luau:269-366`). Placement CFrame = `CFrame.new(pos) * CFrame.Angles(0,
rad(rotY), 0)` on the module origin (`Maps/Blacksite.luau:8`). District 09 adds `doorways` (wall run + door kit,
`Maps/District09.luau:43-47`).

### 4.2 Static map layout format (gem pipeline)

`gem_1.0/blacksite/export/BlacksiteLayout.luau` (JSON twin `blacksite_layout.json`: keys `map, unit, convention,
materials (40), modules (119), placements (996), lights (52)`):

```lua
	convention = "Roblox axes. Module bounds are relative to the module origin (bottom-centre unless 'origin' says eave/top/center). Placement = CFrame.new(pos) * CFrame.Angles(0, rad(rotY), 0) applied to the module origin.",   -- line 7
	modules = {                                              -- line 370
		WH_BaySolid = {
			category = "Warehouse",
			desc = "16-wide wall bay: tilt-up concrete, olive cladding, pilaster",
			origin = "bottom",
			glb = "modules/WH_BaySolid.glb",
			boundsMin = {-8.75, 0.0, -1.4},
			boundsMax = {8.0, 22.05, 0.95},
	placements = {                                           -- line 2134
		{"GroundSlab", {-144.0, 0, 128.0}, 270.0, "Ground"},
	lights = {                                               -- line 3132
		{ pos = {-113.0, 17.25, 92.0}, rotY = 90.0, kind = "surface", color = {226, 236, 248},
		  brightness = 1.3, range = 26, angle = 150, face = "down", zone = "W1", module = "HighBayLight" },
```

The compact row form `{module, pos, rotY, zone}` is what TITAN chunk files should use (Frostline's
`{module, group, x, y, z, rotY, scale}` rows, `gem_1.0/frostline/exports/roblox/FrostlinePlacements.luau:1-3`, add a
group and scale). Two cautions: Canal Ward's `CWLayout.luau:1` stores **Blender** coordinates while Blacksite and
Frostline store Roblox coordinates, so TITAN must state its space in every file header; and non-light anchors are
dropped by the Blacksite exporter (`audit/04:53`), so spawn/objective/nav anchors must be added to the format.

### 4.3 Kit definition format (generated from rig.json)

`src/shared/Environment/Kit/door_wood.luau:4-14,29-41,65-68,80-86`:

```lua
	id = "door_wood",
	displayName = "Wooden Door",
	kind = "door",
	materialCategory = "wood",
	origin = "frame: bottom-centre on floor; leaf states: on the hinge line (1.98, 0, 0)",
	maxDurability = 260,
	fullDestructionAllowed = true,
	resetState = 1,
	boundsMin = Vector3.new(-2.3, 0, -0.56),
	boundsMax = Vector3.new(2.3, 7.82, 0.56),
	...
	states = {
		{
			name = "State0_Intact", label = "Intact", parts = { "Frame", "State0_Intact" },
			durability = 120, traversable = false, effect = "splinter", debris = {  },
			collision = {
				{ cf = CFrame.new(0, 3.75, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1), size = Vector3.new(3.92, 7.46, 0.14), attach = "Leaf", material = "Wood" },
	...
	staticCollision = { { cf = CFrame.new(2.15, 3.9, 0, ...), size = Vector3.new(0.3, 7.8, 1), attach = "Root", material = "Wood" }, ... },
	sockets = { Center = ..., HingeTop = ..., HingeBottom = ..., Handle = Vector3.new(1.6, 3.4, 0) },
	hinge = { pivot = Vector3.new(-1.98, 0, 0), axis = Vector3.new(0, 1, 0), openAngle = 100, openToward = Vector3.new(0, 0, 1), openSeconds = 0.45, closeSeconds = 0.4 },
```

The full schema (every optional block: `toggle`, `light`, `slots`, `fixtures`, `physics`, `protected`, `explosion`,
`valve`, `electrical`, `props`, `cover`) is the `Kit` type at `src/shared/Environment/EnvKit.luau:9-63`. TITAN's
building/interior registry should reuse these field names for anything interactive or destructible, and add
world-only fields (district, chunk, LOD/impostor id, streaming mode, nav hints).

---

## 5. Risks and conflicts (small-arena assumptions)

| # | Assumption | Where | Why it breaks at 64 km2 |
|---|---|---|---|
| 1 | Streaming off | `README.md:73`; `tools/studio/sync.mjs:8,85-87` | A 28,560-stud world cannot be fully replicated to phones. Every client-side "the whole map is present" assumption must be found first (`README.md:73` states HUD and effects expect it). |
| 2 | One map in Workspace, swapped per match | `ArenaSystem.luau:1-6,166-176,178-211` | Moving a whole world Model replicates it all at once; TITAN needs a fixed, pre-placed world. |
| 3 | Global lighting swap per arena | `ArenaSystem.luau:98-118` | District atmosphere has to change per player on the client, not globally on the server. |
| 4 | Whole-arena placement at match start | `MatchSystem.luau:176-192`; `MapPlacer.luau:144-179`; `PropSystem.luau:885-895` | Building every interactive module or prop at runtime for the whole world is a startup and memory spike; must be pre-baked or chunk-lazy. |
| 5 | Global reset at match end | `EnvironmentResetService.luau:23-31`; `Environment.luau:122-127`; `MatchSystem.luau:159-164` | No "match end" in an open world; needs per-object timed restore and chunk-scoped resets. |
| 6 | Broadcast effects | `DestructionService.luau:278`; `HazardService.luau:176,208,396`; `ElectricalService.luau:241`; `EnvironmentResetService.luau:28` | `FireAllClients` with Model references: bandwidth to every player in the world, and nil models on clients that streamed them out. Needs distance-filtered `FireClient`. |
| 7 | Linear scans of all tagged objects | `DestructionService.luau:66-77`; `PhysicsPropService.luau:41-50`; `Environment.luau:100-110` (explosion filter = every destructible); `MapPlacer.luau:309-317` (O(n^2) validation) | Fine for tens of objects, slow for tens of thousands. Use spatial hashing per chunk. |
| 8 | Workspace-wide client scan | `EnvClient.luau:347-350` | Scanning every descendant of a large world stalls a phone. |
| 9 | Combatant lists and per-shot filters | `MapSystem.luau:134-149`; `WeaponSystem.luau:299-325`; `BotSystem.luau:345-360` | Per-shot and per-bot-tick work grows with players x bots; needs cached params and spatial queries. |
| 10 | Floodline is mandatory | `MapSystem.luau:63-94` (errors if pieces missing); `WeaponSystem.luau:300` uses `MapSystem.refs.cosmetic`; `MapSystem.inBounds` uses Floodline `Layout` (`:111-114`) | A TITAN-only place without Floodline would fail at boot. |
| 11 | Arena-sized bounds and ranges | `GadgetSystem.luau:186-200` (drone bounds = arena box); `ArenaSystem.luau:57-59` (spectator distance 40-190); `Config.luau:74` (weapon range 420 studs = 118 m); bot sight 110-170 (`Config.luau:336-338`); env FX distance 90-260 (`EnvConfig.luau:99-108`) | Long sightlines, vehicles and drones need world-scale limits and server-side region bounds. |
| 12 | Two teams, small servers | `Types.luau:4`; `State.luau:14-15`; `Config.luau:9-10` (MaxPlayers 8); brief says 2-16 players (`docs/blackline/BRIEF.md:66`) | Open-world modes (factions, squads, PvE) need N sides and higher caps. |
| 13 | Props budget per server | `EnvConfig.luau:53` (`MaxAwake = 20`) | One global budget across 64 km2 starves busy areas. |
| 14 | All kit templates in ReplicatedStorage | `EnvKit.luau:99-112`; `EnvConfig.luau:221-223`; `RigBuilder.luau:67` | Every client downloads every template; a world kit of hundreds of modules belongs in ServerStorage or streamed chunks. |
| 15 | Instance cost of multi-state modules | `KitBuilder.luau:1-15` | Every instance carries all its state visuals and collision boxes; multiply by thousands of doors and windows. |
| 16 | HQ position and persistence | `FLOW_SPEC.md:161`; `HQBuilder.luau:1262-1265` | HQ sits at about (0, 600, 0) and is Persistent; inside a TITAN place it would overlap the world's airspace and pin memory. Strong hint TITAN should be its own place. |
| 17 | No cross-server infrastructure | grep: no TeleportService / MemoryStore / MessagingService in `src`; `DataService.luau:22-23` (no session lock) | Lobby -> world teleports and cross-place saves need session locking and teleport data. |
| 18 | Manual, GUI-bound import | section 3.3 | The asset count of a city world exceeds what the GUI importer workflow can carry reliably. |
| 19 | Pathfinding at runtime, no modifiers | `BotSystem.luau:92,302,578`; `audit/03:129-133` | Long paths across a city need regional nav, PathfindingModifiers/Links, and path budgets. |
| 20 | `sync.mjs` single-call, destructive install | `tools/studio/sync.mjs:54-56,81-84` | Large generated world-data ModuleScripts may exceed one `execute_luau` call (owner memory already moved 1,160 placements as StringValues in chunks). Keep world data out of the Rojo containers or split it. |

---

## 6. Recommendations (priority order)

**Preserve (use as-is)**

1. The units/axes/origin contract (1 BU = 1 stud for kits, Z up, front -Y, bottom-centre origin, real import mapping
   `(-x, z, y)`), the two-phase lifecycle, typed Config modules, attribute-replicated state, single remote registry,
   and the server-authority rules (`AGENTS.md:36-46`).
2. The Environment kit system as the interaction/destruction layer for TITAN buildings: `EnvKit` schema,
   `rig.json -> Luau` generation, DestructionService/InteractionService/RollingDoor/Electrical/Hazard, Atomic models,
   server ProximityPrompts, "visual never collides, collision boxes are the truth".
3. WeaponSystem validation, the weapons/items framework and RigBuilder, DataService (versioned profile, volatile
   guard, migrations), the mobile ControlsController, DevCommands pattern, `tools/studio/{sync,mcp,kit-proxies}.mjs`
   and `tools/lib/glb-bounds.mjs`.
4. The Blender generator discipline: headless, deterministic, seeded, export -> re-import -> verify -> non-zero exit,
   QC renders, 12-step trackers.

**Extend (adapt to world scale)**

5. Fix the axis documentation once: add the 180-degree note to the gem READMEs or encode the fix in every placer, and
   measure the importer's metre factor (3.57 vs 3.28) with one test import before TITAN commits to "1 BU = 1 m".
   Record the decision in `titan/00_MASTER_INDEX/DECISIONS.md`.
6. Promote the placement format (section 4.1/4.2) into a chunk-indexed world format: one file per chunk, compact rows
   `{id, kit, pos, rotY, flags}`, coordinate space declared in the header, anchors for spawns/objectives/nav/lights,
   and a per-chunk validator derived from `MapPlacer.validate` (spatially hashed, not O(n^2)).
7. Extend the asset contract with a world section: building module grid (8/12/16), storey heights, door 4 x 7.5,
   stair rise/run, per-module and per-chunk triangle and instance budgets, collision proxy rules, LOD/impostor rules,
   shared texture atlases, and naming (`<Module>_<Material>`, `<Module>_Collision`).
8. Make the Environment services chunk-aware: per-region prop budgets, distance-filtered FX, timed per-object
   restore, spatial lookups instead of `GetTagged` scans, templates out of ReplicatedStorage.
9. Unify the three map Blender libraries on `gemkit` (plus the destruction lane's `dst_lib` atlas approach) before
   building any TITAN kit, and add LOD/impostor export to it.
10. Turn ArenaLighting into client-side district atmosphere presets; reuse the Canal Ward weather scripts with their
    distance limits.

**Build new**

11. A TITAN place (separate from the arena game place) with streaming on, fixed chunk Models, and entry by teleport
    from HQ; session locking in DataService before any cross-place save.
12. An automated asset upload path (Open Cloud via the approved Studio MCP permission) plus an in-repo asset-id
    registry, so thousands of modules can be uploaded and re-bound reproducibly.
13. Traversal (vault/mantle/ladders/swim at minimum), world HUD (minimap, compass, waypoints), and vehicles (start from
    `gem_1.0/car/roblox/src/server/CarBuilder.luau`).
14. World-scale AI: regional navigation with PathfindingModifiers/Links and per-region bot budgets.
15. A validation district test harness on Studio MCP (extend `EnvDev.selfTest` / `mapTest`), measuring streaming,
    memory and frame time on the phone emulator before any further districts are built.
