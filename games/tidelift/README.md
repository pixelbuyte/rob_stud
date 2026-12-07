# TIDELIFT

A 1–4 player co-op crane rescue game for Roblox. A crew runs a shared dock crane, hooks a stranded
rescue pod and lands it on the ferry. One friend calls the landing while another drops the pod; a
solo player can do everything with the assisted controls.

This folder holds **Milestone 2, "Complete run"**: the Milestone 1 dock, crane and ferry plus a
warehouse shortcut with a sliding gate, an outer pier, a low causeway and a high loop, three tide
stages, two alternating layouts with three pods per run, three ferry pads, and a ferry lever that
finishes the run after two deliveries. The server ends a run at 360 s. Scope, contracts and
invariants are in [`GAME.md`](GAME.md). Studio-wide rules are in [`/CLAUDE.md`](../../CLAUDE.md).

**Status: Milestone 2 is statically checked only; it has not run in Studio.** Milestone 1 had a solo
Studio pass (two-client and device rows still open). Results go in [`docs/playtest.md`](docs/playtest.md).

**Milestone 3, "Make it come back"** (bolts, saved progress, free crane paints, friend invites,
onboarding analytics, polish) is built to the contracts in `GAME.md` ("Milestone 3 contracts") and
passes the static checks and the mocked server simulation; it has not run in Studio (sections 10–13
of `docs/playtest.md` are all Not run).

## One-time setup

1. Install **Roblox Studio** and sign in.
2. Install a toolchain manager: **Aftman** or **Rokit**.
3. From this folder (`games/tidelift`), install the pinned tools:

   ```sh
   aftman install
   ```

   Accept the trust prompt for each tool. With Rokit, run `rokit install` instead; Rokit reads
   `aftman.toml`. Pins: Rojo 7.4.4, StyLua 2.0.2, Selene 0.27.1. Check them against the official
   release pages before you rely on them (links are in `aftman.toml`).
4. Install the **Rojo Studio plugin**, either with `rojo plugin install` (it installs the plugin
   that matches the CLI) or from the Creator Store. The plugin and CLI must both be on 7.4.x.
5. Make a starting place. Build it from source and open the file in Studio:

   ```sh
   rojo build -o Tidelift.rbxlx
   ```

   Then save it as your own working copy. Avoid the Baseplate template. Its SpawnLocation sits
   inside the dock block and its Baseplate part catches fallen players above the seabed. If you do
   use it, delete both. (MapBuilder disables stray spawns and warns about a leftover Baseplate.)
6. `default.project.json` sets `Lighting.Technology = Future` and `Workspace.StreamingEnabled = false`
   (scripts cannot set Technology). Check both in Properties once: if you sync into an older place
   with `rojo serve`, set them by hand. MapBuilder sets the other lighting values at server start.

## Daily loop

1. From `games/tidelift`, run:

   ```sh
   rojo serve
   ```

2. In Studio, open your working place, then **Plugins → Rojo → Connect**.
3. Press **Play**. The server builds the map, and you spawn on the safe dock facing the training
   platform.
4. Edit Luau in your editor. Rojo syncs each save into Studio. Stop and press Play again to rerun
   the server.

### Saving in Studio (Milestone 3)

Studio reaches DataStores only for a published place with **Game Settings → Security → Enable Studio
Access to API Services** turned on. With it off (the default), the server prints one
`[PlayerData] DataStore unavailable in Studio ...` warning and keeps progress in memory for that
session; the HUD says "Studio test: progress is not saved". With it on, Studio saves to its own store,
`TideliftPlayerData_Studio_v1`, never to the live `TideliftPlayerData_v1`. Pressing **Stop** waits up
to 5 s for the final saves. Publishing needs the owner's approval.

### Multi-client test

With Rojo connected in the edit session, go to **Test → Clients and Servers**, choose
**Local Server** with **2 players**, and press **Start**. Keep **View → Output** open on the server
window and on both clients. Use 3–4 players after 2 work. The checklist is
[`docs/playtest.md`](docs/playtest.md).

### Portable build

```sh
rojo build -o Tidelift.rbxlx
```

This builds a place file from `default.project.json` without Studio. Git ignores `*.rbxlx`.

### Checks (same as CI)

```sh
stylua --check src
selene generate-roblox-std
selene src
rojo build default.project.json -o Tidelift.rbxlx
# strict type check: luau-lsp 1.70.1 and its globalTypes.None.d.luau definitions
rojo sourcemap default.project.json -o sourcemap.json
luau-lsp analyze --platform=roblox --sourcemap=sourcemap.json --definitions=globalTypes.None.d.luau src
# mocked server simulation (tests/sim/README.md)
python3 tests/sim/build.py src && luau tests/sim/harness.luau
```

`selene generate-roblox-std` writes `roblox.yml` here; do not hand-edit it. CI
(`.github/workflows/tidelift-checks.yml`) runs these steps on every push and pull request that
touches `games/tidelift/**` and uploads the built place as an artifact. CI proves that the place
assembles, type-checks and passes the mocked server scenarios. Gameplay is proven in Studio.

## Where the map lives

The map is code, not a hand-built place:

- `src/shared/MapSpec.luau` is the single source of truth: every slab, ramp, rail, sign, prompt,
  crane target and the pod, with exact coordinates.
- `src/server/MapBuilder.luau` turns that data into parts under **`Workspace.TideliftRuntime`**
  every time the server starts.

**Never hand-edit `Workspace.TideliftRuntime` in Studio.** It is destroyed and rebuilt on every
server start, so edits are lost and the map stops matching Git. Change `MapSpec` instead. Tuning
numbers (timers, speeds, ranges) live only in `src/shared/GameConfig.luau`. Record
playtest-driven changes in `docs/playtest.md`.

The game uses no external asset IDs. The only sounds and particle textures are built-in client
content (`rbxasset://`).
Ask the owner before publishing.

## File map

| Path | Becomes / owns |
|---|---|
| `default.project.json` | Rojo v7 mapping (below) |
| `aftman.toml` | Pinned Rojo, StyLua, Selene |
| `stylua.toml`, `selene.toml` | Format (Luau, tabs, width 120) and lint (`roblox` std) settings |
| `GAME.md` | Milestone, module contracts, invariants, controls |
| `src/shared/` | `ReplicatedStorage.TideliftShared` (ModuleScripts) |
| `src/shared/GameConfig.luau` | Every tuning value |
| `src/shared/Theme.luau` | Palette, fonts, UI constants |
| `src/shared/MapSpec.luau` | Map data (source of truth) |
| `src/shared/RoundTypes.luau` | Snapshot, phase, pod, crane and cue types |
| `src/shared/Net.luau` | The remote list; server creates, client waits |
| `src/shared/Signal.luau` | Small server-side event |
| `src/shared/CraneMath.luau` | Crane motion plans and poses (same maths on server and client) |
| `src/shared/RigPose.luau` | Hook point to crane part and pod CFrames |
| `src/server/` | `ServerScriptService.TideliftServer` |
| `src/server/Bootstrap.server.luau` | The only server Script; wires every service |
| `src/server/MapBuilder.luau` | Builds `Workspace.TideliftRuntime` from MapSpec |
| `src/server/Broadcaster.luau` | Coalesced snapshots and cues to clients |
| `src/server/RoundService.luau` | Phase, round ID, deadline, participants, credits, debrief |
| `src/server/TideService.luau` | Tide clock: stages, warnings, water level |
| `src/server/GateService.luau` | Warehouse gate state, collider and flood lock |
| `src/server/PodService.luau` | Pod lifecycle `Ground → Hooked → Delivered`, layouts, flooding |
| `src/server/CraneService.luau` | Console claim and release, crane plans, hook and drop commits |
| `src/server/PingService.luau` | Partner pings from spotter posts |
| `src/server/SafetyService.luau` | Tide-following water reset, WalkSpeed |
| `src/server/PlayerData.luau` | Saved profiles (the only DataStore user), session lock, autosave, `BindToClose`, `EquipPaint` |
| `src/server/Rewards.luau` | Bolts at run end, once per run key |
| `src/server/Funnel.luau` | Onboarding and RunFlow funnel analytics (the only AnalyticsService user) |
| `src/client/` | `StarterPlayer.StarterPlayerScripts.TideliftClient` |
| `src/client/Bootstrap.client.luau` | The only LocalScript; wires the client modules |
| `src/client/ClientState.luau` | Latest snapshot, cues, rate-limited requests |
| `src/client/InputController.luau` | The one action handler, crane key bindings, Locker equip and friend invites |
| `src/client/HUD.luau` | The one ScreenGui: objective, timer, crane buttons, debrief, bolts, Locker, save banner |
| `src/client/CraneView.luau` | Local crane and pod rendering, operator paint, target preview, pings, hum, burst |
| `src/client/WorldView.luau` | Local water level and gate panel poses, tide and gate sounds, water splash |
| `docs/playtest.md` | Studio checklist, results table, tuning log |
| `docs/design-board.html` | Plan drawing and HUD board for Milestone 1 |
