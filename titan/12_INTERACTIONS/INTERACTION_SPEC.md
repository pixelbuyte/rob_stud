# TITAN environmental interactions v1.0

Machine data: `05_WORLD_DATA/interaction_registry.json` (77 interaction types; each has category, moving parts, pivot,
animation method, authority, BLACKLINE reuse, sound, metadata attributes, Blender prep, collision, performance,
validation) and `animation_registry.json` (17 animation methods). No traps, mobs or automated enemies.

## Contract
- **Blender:** every moving part is its own object named `<Asset>_<Part>`, origin at the documented pivot (hinge line,
  slide axis, drum axis, trunnion, slew axis); prompt location as empty `S_Prompt`; custom properties
  `titan_interact=<IX id>`, `titan_pivot=<description>`; open and closed poses checked for intersections.
- **Roblox:** the Atomic model carries attributes `TitanInteract`, `TitanId`, `TitanState` (+ `TitanCircuit`,
  `TitanFloorStops` where relevant). Server creates ProximityPrompts, validates distance (<= 6 studs reach) and
  cooldowns, changes state; clients tween from the attribute (so state survives streaming).
- **Reuse:** doors/windows/glass/shutters/breakers map to BLACKLINE's Environment services (InteractionService,
  DestructionService, RollingDoor, Electrical). New services: Elevator, Train, CableCar/Funicular, Crane, Canal lock,
  Bascule bridge, Swim/Dive/Wade, Terminal UI.

## Families (counts from the registry)
Doors and gates (hinged, double, fire, sliding auto, revolving, keycard, garage, roller, shutter, barn, hangar, barrier),
windows and breakable glass, lights (switch, zone, breaker, stage), containers (drawer, locker, fridge, crate, shipping
container, vending), physics props, traversal (ladder, drop ladder, hatch, roof hatch, swim, dive, wade, hidden room),
transport (elevator, escalator, train, cable car, funicular, moving platform, skybridge doors), machinery (crane,
overhead crane, conveyor, machine panel, big switch), water (spillway gates, canal lock, hydrant), vehicles (drive, boat),
terminals (fictional UI).

## Priority for VD-01
IX_DOOR_HINGED, IX_DOOR_DOUBLE, IX_DOOR_FIRE, IX_GLASS_BREAKABLE, IX_LIGHT_SWITCH, IX_BREAKER_PANEL, IX_SHUTTER_ROLLER,
IX_DRAWER, IX_FRIDGE, IX_LADDER, IX_ROOF_HATCH, IX_HIDDEN_ROOM, IX_ESCALATOR, IX_SWIM, IX_PHYSICS_PROP, IX_TERMINAL.
