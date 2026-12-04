# BLACKLINE Environment (M2): interaction and destruction

This is the Luau side of the destruction lane. The Blender kit (`blackline/blender/destruction`) is a separate lane.
The sync tool ignores this file and `rig_to_luau.mjs` (it only syncs `.luau`).

| Where | Module | Role |
|---|---|---|
| `src/shared/Environment` | `EnvConfig` | All tuning numbers: damage multipliers, interaction, props, lamps, quality presets, surfaces, tags |
| | `EnvNet` | Remotes: `EnvFx` and `EnvImpact`. Both are server → client only; there is no client → server remote |
| | `EnvKit` | Kit data access, mesh lookup, damage-to-state rule |
| | `Kit/*.luau` | Generated from `rig.json`. Don't edit; run `node src/shared/Environment/rig_to_luau.mjs` |
| `src/server/Environment` | `Environment` | Entry point: `init`, `start`, `applyDamage`, `applyExplosion`, `reset`, `build`, `stats` |
| | `KitBuilder` | Kit data plus imported meshes (or box proxies) → a live Model with visuals and collision boxes |
| | `DestructionService` | Durability, state swaps (visual and collision together), protected volumes, eviction on restore |
| | `InteractionService` | Doors, switches, drawers and alarms through server ProximityPrompts |
| | `ElectricalService` | Switch groups, broken and flickering lamps, emergency light when a group goes dark |
| | `PhysicsPropService` | Awake-prop budget, velocity clamps, sleep or anchor, server network ownership |
| | `EnvironmentResetService` | Full in-place restore at match end |
| | `HazardService` | Industrial kit blocks: barrel explosions (+ chain, fire, `Environment.Exploded`), gas valve vents, fuse-box circuits, shelf boxes that become physics props |
| | `CameraService` | Security cameras: keeps the head hit box on the time-based pan sweep (10 Hz), freezes it when broken (`PanFrozen`) |
| | `RollingDoorService` | Roll-up loading doors built from parts: prompts on both sides, occupancy-safe closing |
| | `MapPlacer` | Per-arena placements from `Maps/<ArenaId>.luau` (`Environment.placeForArena`), validation |
| | `EnvDev` | Studio harness: `buildTestRoom()`, `selfTest()`, `mapTest()`, `damage()`, `breachAll()`, `reset()` |
| `src/shared/Environment/Maps` | `Blacksite` | 6 warehouse partitions, 2 loading doors, a glazed security office with 2 windows (layout space) |
| | `District09` | 4 brick partitions (hero-alley chicane, parking lot), 3 brick doorways with wooden doors across building gaps |
| | `Frostline` | Glazed lab office in A_Research (plaster partition + 1 window), plaster baffle in Central Ops |
| `src/client/Environment` | `EnvClient` | Debris, shards, sparks, door swings, lamp flicker, alarm beacons, quality presets, prompt keys |
| | `HazardFx` | Explosion VFX, barrel fires, gas vent jets, valve debris (from EnvFx and the Burning / Venting attributes) |
| | `CameraFx` | Security camera head sweep and blinking LED (local, from `EnvKit.panAngle`; Low poses at 15 Hz) |
| | `SurfaceImpact` | Pooled impact puffs, chips, sparks, marks (ring buffer) and sounds for each material |

## Rules the code keeps

* **Server authority.** Damage only enters through `Environment.applyDamage`, which the validated weapon hook and the
  breaching charge call. Interaction only enters through server ProximityPrompts: the engine checks distance and line
  of sight, and the service adds cooldowns and an optional match gate.
* **State lives in attributes and replicated properties.**
  * Model attributes: `State`, `Durability`, `Open`, `On`, `Powered`, `Broken`, `Flicker`, `Active`, `Emergency`.
  * Part properties: `Transparency`, `CanCollide`, `CanQuery` and `CFrame`.
  * Late joiners therefore get the current state for free. Client one-shot effects older than 1.5 s are skipped.
* **Visual and collision change together, in one server step.**
  * Visual parts never block shots or players (`CanQuery` and `CanCollide` off).
  * Only the active state's collision boxes collide.
  * The breach boxes trace the hole from `rig.json`.
* **No permanent damage to the map.**
  * Walls touching an `EnvProtected` part, walls set `Indestructible`, and kits with `fullDestructionAllowed = false`
    stop at their last state that still blocks.
  * Restored collision pushes characters clear before turning on.
* **Budgets.**
  * Props: at most 20 awake per server (`EnvConfig.Props`).
  * Client effects (`EnvConfig.Quality`, Low to Ultra): debris 15–90 pieces and marks 40–220.
  * Collision is identical at every quality level.

## Instance layout (built by KitBuilder; maps can use the same layout)

```
Model <kitId>  [EnvDestructible | EnvDoor | EnvSwitch | EnvLamp | EnvDrawer | EnvProp]
  attrs: KitId, EnvId, Material, State, StateAt, Durability, MaxDurability, Group?, Indestructible?, Home
  Root        Part (PrimaryPart), the module origin
  Hinge       Part, doors only
  Visual/<PartName>/...   the imported MeshPart (ReplicatedStorage.EnvKitMeshes.<kitId>.<PartName>) or box proxies
  Collision/S<state>_<n>, Static_<n>   invisible Parts from rig.json boxes (attr StateIndex, LeafOffset for doors)
```

Until the GLBs are imported, every visual is a box proxy. A state's proxy is its own collision boxes, so a breached
wall visibly opens, and the whole system can be tested before any mesh import.
