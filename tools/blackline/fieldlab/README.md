# BLACKLINE / B-01 Field Lab

Open BLACKLINE-FieldLab-Playable.rbxl in Studio and press Play. This standalone prototype has no persistent economy. The main game's controls, shop and loadout bindings have not changed.

Use the on-screen buttons or keyboard.

- E equips the visor. Q switches scan on or off. T toggles the simulated thermal palette. Z cycles 1x, 2x, 4x and 8x. C switches camera view.
- L selects the training bot nearest screen center or clears selection. Hold the right mouse button for a temporary lock. R reacquires a visible training bot. The cyan ally is excluded.
- F pauses the selected simulation for three seconds. G takes it offline for three seconds. Both share an eight-second cooldown. No player or NPC health is changed.
- V switches horizontal, vertical and diagonal projections. B advances the preset line. X cuts the highlighted panels. N restores the grid and simulations. A 1.2-second interval applies to cut and reset requests.

The facade uses 24 removable cells. Cut cells and unsupported cells above them fall without collision. The fixed frame remains. The preview has no avatar swing animation or arbitrary mesh slicing. The bot simulation is isolated to the lab. There is no combat or live map integration. Check mobile touch layout, other avatar sizes, first-person clearance and two real clients before rollout.

The script builder uses the project Net module with a lab-only event. Run from the repository root with Lune 0.11.2 and a fresh output path.

```powershell
lune run tools/blackline/fieldlab/build.luau B01-test.rbxl
```

Geometry.luau contains compressed local preview meshes generated from the supplied Blender models. Studio needs editable mesh support to display them. The frame and wearable use vertex colors in this demo. The GLBs contain the material textures. Use b01_facade_assembled.glb for an intact model. The full b01_facade.glb is a library of alternative states that would overlap if shown together.

The Blender coordinate conversion uses negative X, Z, Y. The frame is rotated a further half turn in Art.luau to face the spawn. The initial 24 panel parts and collision frame are created in Scene.luau. Live effects, status and input use Client.luau, while the server manages state and validation. The archived Studio screenshots show one local Play client.
