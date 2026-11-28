# CROSSWIRE

**Win the gunfight, or shoot the switch and drop the bridge.**

An original 4v4 first-person Roblox shooter set in Floodline Station, an open-air station plaza split by a canal. Two teams fight over one Core at mid and score by carrying it to their own deposit pad. Everyone has the same pulse blaster. It shoots players, and it also hits the glowing amber switches (black-framed diamonds) that retract the striped bridge deck or swap which train-platform shutter is down.

**Floodline Station (map v2).** Two compact station entrances, Teal ▲ in the west and Amber ◆ in the east. Each is on a 4-stud terrace with wide steps down, so spawns overlook mid. Three routes connect them:
- **Upper train platform:** on cream stone arches, with a parked train car behind it and shutter gates where it crosses the canal.
- **Center bridge:** a striped deck that retracts between fixed, blue-railed girders. Both crossing ends stay open.
- **Lower canal walk:** ramps down to dry walks and a permanent dry landing under the deck, with shallow water beside it.

The Core sits on a permanent stone pier beside the deck, next to the signal booth that carries the bridge switch. Planters and ticket kiosks break the long sightlines. Roofs are limited to the station awnings.

The design brief is in [CLAUDE.md](CLAUDE.md). This README covers how to run, test, import assets and tune the game.

---

## What's here

| Path | What it is |
|---|---|
| `default.project.json` | Rojo project. It owns exactly three containers, so syncing never touches the map. |
| `src/shared/` → `ReplicatedStorage.CrosswireShared` | `Config` (all tuning), `Net` (remote list), `State` (replicated match state), `Types`, utilities |
| `src/server/` → `ServerScriptService.CrosswireServer` | One server Script plus systems: Map, Team, Switch, Core, Blaster, Match, DevCommands |
| `src/server/Map/` | `FloodlineGraybox` (map generator), `SkinBinder` (attaches Blender meshes), `KitCheck` (import report), `Layout`, `Lighting` |
| `src/client/` → `StarterPlayerScripts.CrosswireClient` | One LocalScript plus controllers: Input, Camera, Effects, HUD, Blaster |
| `tools/blender/build_station_kit.py` | Reproducible Blender kit generator |
| `assets/blender/floodline_station_kit.blend` | Editable kit (written by the script) |
| `assets/kit/*.glb`, `kit_manifest.json`, `previews/` | Exported modules, sizes and roles, preview render |
| `tools/build-place.mjs` | Rojo-free `.rbxlx` builder (Node, no dependencies) |
| `tools/studio/sync.mjs` | Pushes `src/` into an open Studio through Studio's built-in MCP server (no Rojo) |

Rojo-owned: `CrosswireShared`, `CrosswireServer`, `CrosswireClient`.
Studio-owned (sync preserves them): `Workspace.FloodlineStation` (the map), `Lighting`, `ServerStorage.CrosswireKit` (imported meshes), and anything else you add.

---

## Quick start

### Option A: Rojo (recommended for development)

1. Install [Rokit](https://github.com/rojo-rbx/rokit), then in this folder run:
   ```powershell
   rokit install
   ```
2. Install the Rojo Studio plugin:
   ```powershell
   rojo plugin install
   ```
3. Start the sync server, then in Studio open the Rojo plugin and click **Connect**:
   ```powershell
   rojo serve
   ```
4. Bake the map once (see "Bake the graybox" below), turn off streaming, and save the place.

A one-shot place file instead of live sync:
```powershell
rojo build -o build/Crosswire.rbxlx
```

### Option B: no Rojo installed

- **Place file:** `node tools/build-place.mjs` writes `build/Crosswire.rbxlx` with every script. Open it in Studio. The server builds the graybox at runtime if the map is missing, so it's playable straight away.
- **Live Studio:** with Studio open and its MCP server enabled, `node tools/studio/sync.mjs --bake --no-streaming` replaces the three Crosswire containers in the open place, builds the map, and turns streaming off. Add `--studio <name>` when more than one Studio window is open. Save afterwards.

### Bake the graybox into a place

Studio command bar, in edit mode:
```lua
require(game.ServerScriptService.CrosswireServer.Map.FloodlineGraybox).build(workspace, { replace = true })
```
This removes the template `Baseplate` and neutral `SpawnLocation` if present, builds `Workspace.FloodlineStation`, and applies the lighting preset. Also, by hand in Studio:
- `Workspace.StreamingEnabled = false`. The arena is small, and the HUD and effects expect the whole map to be present.
- `Lighting.Technology = Future`. Scripts cannot set this; it makes the neon falloff look right.

Editing the map by hand is fine. Keep the folder and part names the systems look for (listed at the top of `FloodlineGraybox.luau`), save decks **extended** and shutters **down**, and keep `SwitchId` attributes on switch targets.

---

## How a match plays

- **Teams:** Teal (▲, west) vs Amber (◆, east), auto-balanced. Two players minimum (`Config.Match.MinPlayers`), eight intended.
- **Flow:** Waiting → PreMatch (6 s) → Active (4:00) → PostMatch (8 s) → next match. First to 3 wins. When time runs out the leader wins. A tie goes to 30 s of sudden death, then a draw. Every match resets scores, switches, the Core and players. Ending a match also cancels any pending switch change.
- **Respawn:** 5 s, with a 2 s spawn shield that ends early when you fire.
- **Blaster (server-authoritative):** 100 HP, 25 damage, 6 shots/s, 24 rounds, 1.5 s reload, 300 stud range, no friendly fire.
- **Core:** the nearest living player in range picks it up. The carrier keeps shooting, glows in their team colour and has a marker. On elimination or disconnect it drops at the carrier's last solid footing; if that spot is gone (for example a retracted deck) it returns to mid. Left alone for 10 s it returns to mid. Scoring resets it.
- **Bridge switch** (amber diamond on the signal booth roof, beside the Core): for 1 s the deck flashes, the four warning lamps at the bridge ends blink and a beep sounds. Then both striped deck halves slide 16 studs under the plazas for 6 s, while the lamps keep pulsing. Anyone on the deck drops 12 studs, unhurt, onto the dry landing. The opening shows the canal, water and pipes below. The deck waits while a body is inside its volume; after 3 s it snaps back and lifts that player onto it. The deck's mesh is parented inside the moving deck model, so mesh and collision move together.
- **Shutter switch** (amber diamond hanging from the signal gantry over the train platform): swaps which platform gate (west or east, where the platform crosses the canal edges) has its center shutter down. The opening about to close shows a pulsing red curtain for 1 s. Each gate has permanent side bypass lanes. If the doorway stays blocked for 1.5 s, the swap is skipped ("jammed").
- **Cooldown:** each switch has its own 12 s cooldown from activation. Hits during the cooldown are ignored.

## Arenas (map rotation)

Every match runs on the next map in `Config.Arenas.Rotation`:

| Map | Mode | Where it lives |
|---|---|---|
| Floodline Station | Core (first to 3 captures, switches) | `Workspace.FloodlineStation` |
| Blacksite, Frostline, District 09, Canal Ward | Team deathmatch (first to `Config.Match.TdmKillsToWin`, 30) | `ServerStorage.CrosswireArenas.<Name>` |

- `src/server/Systems/ArenaSystem.luau` moves the chosen map into Workspace, parks the previous one (Floodline included) in `ServerStorage.CrosswireArenas`, and applies that map's lighting. Only one map is ever in Workspace, so all of them sit at the origin.
- The Core is hidden and the switches idle on deathmatch maps. Bots hunt the nearest enemy there, and the HUD shows the map name and kill target.
- Each arena Model carries a `Spawns` folder (3 SpawnLocations per team, TeamColor Teal / Deep orange), an `ArenaLighting` Configuration (Lighting values as attributes plus Atmosphere / ColorCorrection / Bloom children), the attributes `DisplayName` and `Mode`, and, for open maps, a `Bounds` folder of invisible walls.
- The arenas are Studio-owned (imported meshes); Rojo never touches them. The source places are `gem_1.0/<map>/roblox/<Map>.rbxl` (Canal Ward was imported straight into the game).
- Enterable buildings: Frostline's doors are open (door panels hidden, collision cut) with furnished interiors in B, C, G, H and F; A has its lab. Blacksite's warehouses, admin block and workshop were already open. District 09 (ramen row, garage) and Canal Ward (ramen bar, pharmacy) open through their shop windows: an invisible collision shell with window gaps replaces the solid building box, and cover is cloned from Blacksite props.
- Studio test commands: `/cwmaps` lists the rotation, and `/cwmap <floodline|blacksite|frostline|district09|canalward>` queues the next match (`/cwend` to get there now).

## Bots

AI players top each team up to 4 (humans plus bots), so you can play solo, and they step aside as people join. They never run a match without a human in the server.
- **Same rules as humans:** health, speed, spawn shield, 5 s respawn, and the same blaster cadence, magazine, reload and damage. They fire through the same server code as your shots.
- **Routes:** they pathfind over the real routes (deck, canal walk, platform), strafe while fighting, and need a reaction delay before shooting, with some aim error.
- **Core:** runners go for the Core, roamers hold points on the three routes, and bots escort a teammate carrier or chase an enemy carrier.
- **Switches:** they shoot the bridge switch when an enemy carrier (or a crowd) is on the deck, and sometimes the shutter switch when enemies hold the platform.
- **Tuning:** `Config.Bots` holds the fill size, minimum humans and the Easy/Normal/Hard skill presets.

## Controls

| | Keyboard / mouse | Touch | Gamepad |
|---|---|---|---|
| Fire (hold) | LMB | FIRE (one button, right side; an optional left FIRE for thumb-aim players is off by default: `Config.Input.LeftFireButton`) | R2 |
| Aim (zoom) | RMB hold | AIM toggle | L2 |
| Reload | R | R | X |

## Tuning

Everything lives in `src/shared/Config.luau`: match timings, blaster stats, the fire-rate burst tolerance, lag tolerance, Core radii, switch timings, occupancy defer times, team colours and symbols, sounds, and the kit contract. Map dimensions are in `src/server/Map/Layout.luau`, and the geometry itself is in `FloodlineGraybox.luau`.

---

## Testing

### Studio-only dev commands

Type these in chat during a Studio playtest. They never run in live servers.

| Command | Effect |
|---|---|
| `/cwsolo`, `/cwduo` | Set min players to 1 or 2 |
| `/cwend` | End the current phase (from Active it goes straight to results) |
| `/cwtime 10` | Set the phase clock to 10 s |
| `/cwscore teal` | Score for a team |
| `/cwbridge`, `/cwshutter` | Fire a switch (cooldown still applies) |
| `/cwdummy` | Spawn an enemy target dummy 16 studs ahead |
| `/cwkill` | Eliminate yourself (drop test) |
| `/cwtp core\|deck\|landing\|tealpad\|amberpad\|platform\|amberexit` | Teleport |
| `/cwbots`, `/cwbots 2`, `/cwbots off` | Show the bot roster, set the per-team fill size, or turn bots off |
| `/cwbotskill easy\|normal\|hard` | Bot difficulty |
| `/cwstate` | Print the replicated state to the output |

From the Server datamodel or a test script: `game.ServerStorage.CrosswireDev:Invoke("/cwbridge")`.

### Two-client match (first playtest gates)

1. Studio → **Test** tab → **Clients and Servers** → set **2 players** → **Start**.
2. Both clients land on opposite teams, and the match starts after the 6 s PreMatch.
3. Work through the gates:
   - **Elimination and respawn:** four hits kill; the kill feed updates on both clients; respawn after 5 s.
   - **Core:** pick it up at the island. Run it home and confirm the score on both clients. Pick it up and `/cwkill`: it drops where you last stood. Wait 10 s: it returns to mid.
   - **Simultaneous pickup:** both players touch the Core at once. Exactly one carrier, shown the same on both screens.
   - **Disconnect while carrying:** close one client's window while it carries. The Core drops, or returns if the spot is unsafe.
   - **Bridge:** carrier on the deck; the other client shoots the bridge switch. Both see the flash, the deck retracts, the carrier lands alive in the trench. Stand in the gap as it returns: it waits, then lifts you.
   - **Shutters:** shoot through the closed center opening (blocked), then through a side bypass (hits).
   - **Duplicate hits:** shoot a switch twice in a row. Only the first counts until its chip shows READY again.
   - **End during a warning:** `/cwbridge` then `/cwend` within 1 s. The deck never retracts, and the next match starts clean (0–0, Core at mid, switches ready).
   - Confirm both clients show the same deck, shutter, score and clock throughout.
4. Then run a full 4v4 (8 clients, or real players) to check spawn exits, route times, and whether both switches are worth shooting.

### Touch HUD

Studio → **Test** → **Device** → pick a phone (for example iPhone XR) → Play. You should see right and left FIRE, R and AIM, the default thumbstick and jump button, and the compact top bar, health and ammo. Check performance on a real phone before releasing.

---

## Blender kit

### Build it

```powershell
& "C:\Program Files\Blender Foundation\Blender 5.2\blender.exe" --background --python-exit-code 1 --python tools/blender/build_station_kit.py
```
(If `blender` is on your PATH, `blender --background --python-exit-code 1 --python tools/blender/build_station_kit.py` does the same.)

It writes `assets/blender/floodline_station_kit.blend`, one GLB per module in `assets/kit/`, `assets/kit/kit_manifest.json`, and a preview render in `assets/kit/previews/`. A full build takes about 35 s, and reruns produce byte-identical GLBs. The script is the source of truth: change it and rerun rather than re-exporting by hand. It deliberately does not call `read_factory_settings`, because in background mode that resets preferences and can uninstall Blender extensions; its docstring explains this.

Re-import check (sizes, names, roles of every GLB):
```powershell
& "C:\Program Files\Blender Foundation\Blender 5.2\blender.exe" --background --factory-startup --python tools/blender/verify_station_kit.py
```

Measured kit (W×H×D studs / triangles): WallPanel 8×12×1 / 1196 · FloorTrim 8×0.5×2 / 740 · Railing 8×3.5×0.5 / 284 · PipeBank 8×3×1.5 / 1416 · BridgeDeckSkin 12×1.6×16 / 1480 (inner end at +X) · ShutterSkin 6×10×0.8 / 884 · SignalLamp 2×4×1.5 / 776 · SubwayCarShell 30×10×10 / 4500 (cab at +X).

### Kit contract

- 1 Blender unit = 1 stud, Z up, every module built at the origin with its origin at bottom-center.
- The display face points to Blender −Y (Front view).
- Each module is split into one mesh per material role, named `<Module>_<Role>`. Roles: Concrete, Enamel, Sign, Metal, Grate, Dark, Neon, Glass, Water, Paint, Rust.
- Modules (W × H × D studs):
  - Station kit: WallPanel 8×12×1, FloorTrim 8×0.5×2, Railing 8×3.5×0.5 (blue), PipeBank 8×3×1.5, BridgeDeckSkin 12×1.6×16 (hazard-striped), ShutterSkin 6×10×0.8, SignalLamp 2×4×1.5, SubwayCarShell 30×10×10 (the train car).
  - Plaza pass: StoneArch 8×10×2, StonePanel 8×12×1, PavingTile 16×0.3×16, SignalBooth 6×8×6, WarningLamp 1.2×1.6×1.2, Planter 8×3×3, TicketKiosk 3×7×3, Awning 10×1.5×5.
- Material roles: Concrete, Enamel, Sign, Metal, Grate, Dark, Neon, Glass, Water, Paint, Rust, Stone, Terracotta, Blue, Hazard, Foliage.
- Previews: `assets/kit/previews/kit_overview.png`, `plaza_vignette.png`, `closeups.png`.

### Import into Studio: check one wall first

1. **File → Import 3D** → `assets/kit/WallPanel.glb`. In the importer, set **Scale Unit = Stud** and keep **World Up = Top**. Insert it.
2. Create `ServerStorage.CrosswireKit` (a Folder) and move the imported model into it, named exactly `WallPanel`.
3. Command bar:
   ```lua
   print(require(game.ServerScriptService.CrosswireServer.Map.KitCheck).run())
   require(game.ServerScriptService.CrosswireServer.Map.KitCheck).preview()
   ```
   The report shows size against the 8×12×1 contract, the implied unit scale, axis order, detected front, pivot offset and material roles. `preview()` dresses the map. Fly to the **KitReference** area outside the west wall: the ImportSlot (fitted WallPanel) sits beside the gray 8×12×1 ReferenceWall, so you can compare size, orientation, pivot and materials.
4. When the wall checks out, import the other fifteen GLBs the same way into `ServerStorage.CrosswireKit` and run `KitCheck.run()` again. `KitCheck.clear()` returns the map to plain graybox.
5. **Check it in Play mode:**
   - Press Play. The output should print "Attached Blender skins to N parts".
   - From the amber station exit, the deck, booth, arches, paving, railings and train car should all show their meshes.
   - Type `/cwbridge`. The striped deck mesh should slide out together with its collision, and the warning lamps should blink.

Before importing anything you can test the binder: `node tools/studio/kit-proxies.mjs` prints Luau that builds box stand-ins from the real GLB bounds.

At runtime the server attaches skins automatically when `CrosswireKit` exists. Roblox parts remain the only collision and shot geometry: skins are anchored, non-colliding, `CanQuery = false` children of the part they dress. The deck and shutter skins ride inside the moving models, so the mesh and the functional geometry always move together. The binder fits meshes to each part, which makes unit scale harmless, and turns a module around if its detail faces the wrong way.

---

## Verification status

**Ran in Roblox Studio (solo playtest through Studio's MCP server, 2026-11-26):**
- All 27 scripts compile.
- The graybox builds (263 parts).
- Spawning: Teal spawn, blaster prop, health regen removed.
- **Bridge:** a real shot at the switch gives a 1 s warning; the deck retracts and the player on it lands alive in the trench at Y=3. After 6 s the deck returns and goes into cooldown.
- **Deck restore with a body inside:** the deck waits 3 s, then returns and lifts the player onto it.
- **Shutter:** it swaps, and a duplicate hit in the same frame is ignored.
- **Shots:** a shot through the closed shutter is blocked. Bypass-lane shots: 3 hits and an elimination, with kill feed. A shot origin faked behind cover is rejected. A bunched burst of 6 fires 4.
- **Core:** pickup and score work. Drop at the carrier's last footing, then a 10 s return to mid. A teleport-to-pad exploit is rejected, and an honest walked carry scores.
- **Match:** time-out with the leader winning; tie to sudden death to draw. Ending a match during switch warnings cancels them, and the next round is clean (0–0, Core home, switches ready).
- **HUD:** desktop, and touch in the iPhone emulator.

**Map v2 and bots (2026-11-27, solo Studio playtests through the MCP server):**
- **Bots:** 7 bots filled the teams around one human and the match started on its own. Bots fought, took damage, died and respawned. A bot carried the Core home and scored, bots shot the shutter switch (gates swapped) and the bridge switch (deck retracted).
- **Bridge, client vs server:** during a retraction the client's deck positions (X ±24), shutter state and barrier arms matched the server exactly.
- **Skin chain:** box stand-ins built from the real GLB bounds passed `KitCheck` for all modules. The deck skin box matched its collision box and moved with it.
- **Touch HUD on the Galaxy A06 preset (800×360):**
  - Score and timer top center, health top left, ammo top right.
  - One FIRE button, which clears the jump button.
  - The crosshair and the route ahead stay clear.
- **Screenshots:** in `docs/screenshots/`.

**Still to run locally:**
- Importing the 16 GLBs into Studio (it uploads assets to your account) and checking the dressed map in Play.
- Two real clients: simultaneous pickup, disconnect while carrying, and both screens showing the same state.
- A full 8-player match.
- A real phone.
- Importing the GLBs into Studio and running `KitCheck`.
- Opening `build/Crosswire.rbxlx` in Studio. It is written but has not been opened yet.

**Known follow-ups:**
- Raycast params are rebuilt for every shot. Sounds create a new instance per shot. Decks and shutters are moved on the server with per-frame `PivotTo`, so the 0.35 s slide can look slightly stepped on clients.
- No lag-compensation history; claimed hits use a ping-scaled tolerance instead.

## Asset sources and licenses

| Asset | Source | License |
|---|---|---|
| All code, the graybox and the Blender kit | Written for this project | Yours |
| Sounds (`rbxasset://sounds/...`) | Ship with the Roblox client | Roblox platform assets; placeholders. Swap the IDs in `Config.Sounds` for Creator Store audio you own or licensed |
| Fonts (Gotham) | Roblox built-in | Roblox platform |
| Kenney Prototype Kit | Not used | (CC0 if you add it later) |

No third-party meshes, textures or audio are bundled.

## Monetization (after the bridge play is fun)

Blaster skins, tracer colours and victory animations, all cosmetic so both teams play by the same rules. Hook points: the viewmodel and third-person prop (`BlasterController.buildViewmodel`, `TeamSystem` `attachBlaster`) and the tracer colour (`EffectsController.tracer`).
