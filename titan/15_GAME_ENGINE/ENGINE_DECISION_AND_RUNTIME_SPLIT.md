# Engine decision and Blender/runtime split v1.0 (2026-12-01)

## Decision
**Roblox is the engine** (owner platform requirement; TITAN is an expansion of the live BLACKLINE game). Unreal Engine 5,
Unity and Godot were studied for techniques only (owner directive 1 s.17, 2 s.18). The directive's request for an engine
recommendation "supported by documented evidence" is answered by the platform requirement itself; the comparison below
records what each engine would change, so a future port is not blocked.

| Topic | Roblox (chosen) | Unreal Engine 5 | Unity | Godot 4 |
|---|---|---|---|---|
| Large worlds | Instance streaming, SLIM far LOD, float32 positions (precision core <= 8k studs, D-009) | World Partition, HLOD, Large World Coordinates (doubles), Nanite | Addressables / additive scenes, floating origin by hand | Manual chunk streaming, doubles build optional |
| Multiplayer | Built-in replication, servers, matchmaking, mobile | Dedicated servers, replication graph, you host | Netcode/third party, you host | High-level multiplayer, you host |
| Mobile reach | Native, huge audience | Possible, heavy | Strong | Possible |
| Blender path | GLB/FBX -> MeshParts, 20k tris/mesh, 1 material per mesh preferred | FBX/USD/glTF, Nanite meshes | FBX/glTF | glTF native |
| Cost to TITAN | Reuses BLACKLINE systems (audit) | Rebuild everything | Rebuild everything | Rebuild everything |

Export notes for the alternatives are in `05_WORLD_DATA/export_config.json` (`other_engines`). Keeping Blender sources in
metres means Unity/Godot imports are 1:1 and Unreal needs x100.

## What Blender builds vs what needs runtime code

| Feature | Blender delivers | Runtime (Luau, main session) |
|---|---|---|
| Terrain, water surfaces | tiles/heightmap, water meshes | Terrain water, swim/dive states, wave settings |
| Buildings + interiors | kit modules, assembled shells, floor plates, furniture | streaming modes, SLIM, Atomic grouping |
| Doors / windows / shutters / glass | separated moving parts, pivots, 3 damage states | EnvKit InteractionService / DestructionService (reuse) |
| Elevators / escalators | car, doors, shaft, pivots, floor stop list | ElevatorService (new), escalator velocity |
| Trains / metro / cable car / funicular | rolling stock, track, catenary, cabins | Train/CableCar services (server splines) |
| Vehicles / boats | shells, wheels, doors, pivots | constraints vehicles, network ownership, speed checks |
| Cranes / machinery / conveyors | moving parts + pivots | operator controls, prismatic/hinge servos |
| Lighting | fixture meshes, emissive materials, light anchor empties | Light objects, circuits, day/night, weather |
| Destruction | intact/damaged/broken meshes + debris | server durability state machine |
| Collision | proxy dims / `_COL` meshes | Parts, groups, fidelity |
| Audio | zone volumes (empties) | SoundService zones |
| Movement (vault, ladder, slide) | ladder/vault marker empties | character controller |
| Multiplayer | — | everything |

Blender alone is not a game engine: nothing in `08_BLENDER_SCRIPTS` claims runtime behaviour.
