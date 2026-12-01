# CROSSWIRE — Claude Code build brief

> **BLACKLINE (from 2026-11-28).** This project is being rebuilt into BLACKLINE, a full competitive FPS. Read `AGENTS.md` (who owns which folders, rules for parallel sessions), `DEVELOPMENT.md` (decisions, milestones), `TASKS.md`, and `docs/blackline/ASSET_CONTRACT.md` before working. The CROSSWIRE brief below still describes the code that exists today; where it conflicts with `docs/blackline/BRIEF.md` (art style, weapons, modes), BLACKLINE wins.


Player pitch: **Win the gunfight or shoot the switch and drop the bridge.**

Build an original Roblox first-person arena shooter for 4v4. It should feel like laser tag inside a flooded neon metro station. Players shoot each other directly, and the same blaster can hit marked switches that change the available routes. Keep the art stylized, with bright energy effects, readable avatars, and toy-like blasters.

## Build order

### 1. Make a complete match with Studio parts

- Use one map, Floodline Station. Support a configurable two-player minimum for local tests and eight players in the intended match. Put players on opposing teams and respawn them after five seconds during active play.
- Give every player the same automatic pulse blaster. Start with 100 health, 25 damage per hit, 6 shots per second, a 24-shot magazine, and a 1.5-second reload. These are tuning values. Support keyboard/mouse and touch fire, aim, and reload from the first playtest.
- Place one Core at the midpoint. Either team can pick it up and score by carrying it back to its own protected-side deposit pad. The carrier remains able to shoot. On elimination or disconnect, drop it at the last grounded location if safe, or return it to center. Return an unattended Core after 10 seconds and reset it after every score.
- First to three scores wins. If the four-minute timer expires, the leader wins. A tie goes to 30-second sudden death, followed by a draw if nobody scores. Reset scores, switches, Core, and players for the next match.
- Give the HUD an objective marker, score, clock, ammo, and switch warnings. Show a distinct indicator on the Core carrier.

### 2. Add the two shootable switches

| Switch | What a valid shot changes | Player feedback |
|---|---|---|
| Bridge switch | Retracts the middle bridge deck for 6 seconds. Anyone on it drops safely to the lower service lane. The side routes remain available. | The deck flashes and sounds a short warning for 1 second before retracting. |
| Shutter switch | Swaps which of two center openings has a sightline blocker. Both openings have permanent side bypasses. | Flash the opening that is about to change before swapping. |

Each switch has its own server cooldown. Start with 12 seconds from activation, including the warning and bridge duration. Ignore repeat hits during that window. Keep functional platforms and barriers anchored. Before restoring the deck or placing a shutter, check the affected space for characters. Defer briefly if occupied and skip the change if the space stays blocked. Reset cleanly on round end. Keep the change reversible even if the game resets halfway through the warning.

The client plays immediate aiming, recoil, and firing feedback. The server owns ammo, accepted fire timing, hit results, switch state, Core possession, and score. Validate finite shot vectors, plausible proximity of the reported origin, alive status, fire rate, ammo, range, friendly fire, and line of sight against current match geometry. Resolve the first blocking hit server-side, including switches. Keep client visual effects and decorative meshes out of the shot query.

### 3. Art pass for Floodline Station

Start roughly 180 × 120 studs with a 12-stud height split between the bridge and lower lane. Move walls and cover based on playtests. Give both spawns comparable travel times to the Core and two exits screened from direct enemy sightlines.

| Route | Layout and landmark | Role |
|---|---|---|
| Upper catwalk | Ramps at both ends, a hanging signal gantry, and breaks in cover | An elevated angle on the objective with exposed crossings |
| Center bridge | A short crossing above the lower lane and a bright Core pedestal on an adjacent permanent platform | Fastest path through mid, with a shootable bridge switch |
| Lower service tunnel | A shallow-water set dressing strip, pipes, two bends, and ramps back to both sides of mid | A covered flank and a safe place to land when the deck retracts |

Use warm amber on one spawn and teal on the other, with letters and geometric symbols for team and route markers. Keep switch targets bright and consistent across the station. Put a derailed metro car behind a boundary as a landmark. Keep the shooting lanes and collision edges readable at a glance.

Create a repeatable Blender Python script for a kit of wall panels, floor trim, a rail, pipe banks, a shutter skin, a bridge-deck skin, a signal light, and the metro-car shell. Save an editable .blend and export individual named modules as .gltf or .glb. Use a common grid and predictable origins. Prove one wall module imports correctly before batch export by comparing it to a reference block in Studio. Check scale, axis, pivot, materials, and the imported model hierarchy. Use Studio parts for gameplay collision and query geometry. When a switch changes a route, the visible mesh and functional geometry must change together.

Suggested command once the generator exists:

```
blender --background --python-exit-code 1 --python tools/blender/build_station_kit.py
```

## Repo deliverables

- `default.project.json` and `src/` for Rojo-managed Luau. Keep shared configuration in ReplicatedStorage, authoritative systems in ServerScriptService, and input, camera, HUD, and effects under StarterPlayer.
- A repeatable Studio-parts graybox generator and an editable local Studio place with the graybox wired up. Preserve manually imported map assets in Studio by keeping the source-sync mapping scoped to the instances Rojo owns.
- `tools/blender/build_station_kit.py`, the editable .blend, and named kit exports.
- A README with exact run, import, and multiplayer test steps, plus an asset-source and license list. If you cannot run Studio or Blender in this environment, document the checks that need to be run locally.

**First playtest gates:** From two clients, verify an elimination, respawn, Core pickup, drop, timeout return, deposit, match end, and clean round reset. Test simultaneous Core pickup, player disconnect while carrying, shots blocked by a shutter, duplicate switch hits, bridge restoration with a player present, and a round ending during a switch warning. Confirm that both clients see the same route and score. Then run a full 4v4 to check spawn exits, route times, and whether both switches are worth shooting. Check the touch HUD in the device emulator and verify performance on a real phone before releasing.

After the first map is fun, add blaster skins, tracer colors, and victory animations. Keep these cosmetic so both teams play by the same rules.

## References

- Rojo: https://github.com/rojo-rbx/rojo
- MCP for Blender (optional live editing): https://github.com/ahujasid/mcp-for-blender
- Khronos glTF-Blender-IO (exporter reference): https://github.com/KhronosGroup/glTF-Blender-IO
- Blender command line: https://docs.blender.org/manual/en/4.5/advanced/command_line/index.html
- Kenney Prototype Kit (optional CC0 placeholders): https://kenney.nl/assets/prototype-kit
- Roblox Studio Importer: https://create.roblox.com/docs/studio/importer
- Roblox raycasting: https://create.roblox.com/docs/workspace/raycasting
- Roblox shot validation: https://create.roblox.com/docs/scripting/security/client-server-boundary#weapon-targeting
- Roblox testing modes: https://create.roblox.com/docs/studio/testing-modes

---

## Working notes for Claude (how this repo is laid out)

- Rojo owns four containers: `ReplicatedStorage.CrosswireShared` (`src/shared`), `ReplicatedFirst.BlacklineFirst` (`src/first`: landscape lock + loading screen), `ServerScriptService.CrosswireServer` (`src/server`), and `StarterPlayer.StarterPlayerScripts.CrosswireClient` (`src/client`). The map (`Workspace.FloodlineStation`), lighting, and imported kit meshes (`ServerStorage.CrosswireKit`) are Studio-owned and survive a sync.
- One server Script (`src/server/init.server.luau`) and one LocalScript (`src/client/init.client.luau`); everything else is a ModuleScript with a two-phase `init()` / `start()` lifecycle.
- All tuning numbers live in `src/shared/Config.luau`. Replicated match, Core, and switch state live as attributes on `ReplicatedStorage.CrosswireState` (see `src/shared/State.luau`). Remotes are declared once in `src/shared/Net.luau`.
- Graybox generator: `src/server/Map/FloodlineGraybox.luau`. The server builds it at runtime when `Workspace.FloodlineStation` is missing. Bake it into a place from the command bar with `require(game.ServerScriptService.CrosswireServer.Map.FloodlineGraybox).build(workspace, { replace = true })`.
- Map conventions the systems rely on: decks are saved extended, shutters are saved deployed (down), and switch targets carry a `SwitchId` attribute. Parts with a `Skin` attribute get Blender meshes attached by `src/server/Map/SkinBinder.luau` (modes Tile / Grid / Fit). Parts with `WarningLamp=true` flash on clients during the bridge warning.
- Map v2 (art-pass direction): an open-air plaza split by a canal. Upper train platform on stone arches, with the shutter gates at X=±17; striped bridge deck between fixed railed girders, open at both ends; lower canal walk with a dry landing under the deck. The Core and signal booth (bridge switch) sit on a permanent pier. Station entrances are on 4-stud terraces. Palette: cream stone, terracotta paving, blue railings, amber hazard for switch-controlled things, teal/amber team accents.
- Bots: `src/server/Systems/BotSystem.luau` (server AI, Workspace.CrosswireBots, attributes CrosswireTeam/CrosswireBot). Every system treats "combatants" as player characters plus bots (`MapSystem.combatants()`); bots fire through `BlasterSystem.npcFire`. A match needs at least one human.
- `tools/studio/kit-proxies.mjs` builds box stand-ins from the real GLB bounds, to test SkinBinder without uploading assets. `tools/lib/glb-bounds.mjs` prints per-mesh bounds from a GLB.
- Blender kit: `tools/blender/build_station_kit.py` builds `assets/blender/floodline_station_kit.blend` and `assets/kit/*.glb` (1 Blender unit = 1 stud, Z up, origin bottom-center, front toward -Y).
- Map rotation: `src/server/Systems/ArenaSystem.luau`. Floodline (Core mode) plus the gem 1.0 arenas in `ServerStorage.CrosswireArenas` (Blacksite, Frostline, District09, CanalWard; team deathmatch). Each arena Model has `Spawns`, `ArenaLighting`, attributes `DisplayName` / `Mode`. Kills score through `BlasterSystem.Eliminated`; `CoreSystem.setEnabled(false)` hides the Core on deathmatch maps. Dev: `/cwmap <id>`, `/cwmaps`.
- Studio-only test commands (chat `/cw...` or `ServerStorage.CrosswireDev:Invoke(...)`) live in `src/server/Systems/DevCommands.luau`; they never run outside Studio.
