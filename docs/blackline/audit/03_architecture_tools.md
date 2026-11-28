# Audit 03: architecture, bots, tooling, testing, repository hygiene

Scope: brief part A sections 01, 22, 23, 24, 26, 27, 28, 29 and 30, checked against the existing CROSSWIRE code. Paths are relative to the project root `rob_stud/`, and every claim cites a file:line I read. I changed nothing in the project. All sizes below come from read-only `du`/`find`.

**Headline:** the runtime has a sound base: 29 of 29 Luau files are `--!strict`, the require graph has no cycles, and server, client and shared code are cleanly split. The *project* around it is not safe to rebuild on yet. There is no git, the folder is 1.8 GB inside OneDrive, there are no tests, and code reaches the live place through a script that destroys and recreates the containers. The real map content exists only in the Team Create cloud place. Fix those before any BLACKLINE feature work.

## 1. Requirement status

| Brief req | Status | Evidence |
|---|---|---|
| 01 Inspect the project and existing assets | PARTIAL | This audit series. README "Verification status" (README.md:225-259) already separates what was run from what was not. |
| 01 DEVELOPMENT.md / TASKS.md | MISSING | The root has only CLAUDE.md and README.md (`ls -la` of the root). |
| 01 AGENTS.md | PARTIAL | CLAUDE.md "Working notes" already holds the conventions (lifecycle, Config, State, map contract). |
| 01 Git and checkpoints | MISSING | There is no `.git` (`find -maxdepth 3 -name .git` is empty). `.gitignore` exists (.gitignore:1-12). |
| 01 "Don't claim it works because code exists" | DONE (as practice) | README.md:249-255 lists two real clients, 8 players, a real phone and the unopened `.rbxlx` as not yet run. |
| 22 Versioned profile, DataStore, sessions, migrations, BindToClose | MISSING | Not found (searched DataStore, ProfileService/ProfileStore, MemoryStore, BindToClose in src, tools and gem_1.0). |
| 22 No leaderstats as the economy | DONE (vacuously) | Not found (searched `leaderstats`). |
| 23 Typed Luau | DONE | `--!strict` in 29/29 src files, e.g. init.server.luau:1 and BotSystem.luau:1. |
| 23 Server / client / shared split | DONE | default.project.json:7-23. |
| 23 Services / GameModes / Controllers tree | PARTIAL | `Systems/` plus a fixed ORDER list (init.server.luau:10-11). There is no GameModes: the mode is an enum, `"Core" \| "TDM"` (ArenaSystem.luau:26). |
| 23 Inactive maps in ServerStorage | DONE | ArenaSystem.luau:131-136. README.md:100. |
| 23 Config modules for tuning | DONE | src/shared/Config.luau (Match at :8-22, Arenas at :26-29, Bots at :211-216). |
| 23 No circular deps or monoliths | DONE / PARTIAL | The require graph is a DAG (MapSystem is a leaf; MatchSystem and DevCommands sit at the top). The largest files are BotSystem (829 lines), FloodlineGraybox (787) and HudController (645). |
| 23 No unnecessary polling | PARTIAL | The bot roster polls every 1 s (BotSystem.luau:820-826) when it could react to PlayerAdded/Removing. |
| 23 `tests/`, `blender/`, `assets/` layout | PARTIAL | `assets/` and `docs/` exist. Blender scripts are split between `tools/blender/` and `gem_1.0/*/scripts/`. There is no `tests/`. |
| 24 StreamingEnabled where appropriate | CONFLICT | The README says to turn it off (README.md:73), and sync has `--no-streaming` (sync.mjs:85-87). That is fine for a 180x120 arena. It needs revisiting for 16-player maps. |
| 24 Effect pooling, profiling, performance report | MISSING | README.md:258 notes a new Sound per shot and RaycastParams rebuilt per shot. No profiler data or report exists. |
| 26 Analytics | MISSING | Not found (searched AnalyticsService). |
| 27 Blender Python for repeatable assets | DONE | tools/blender/build_station_kit.py (1760 lines) plus an independent re-import check, verify_station_kit.py:107-196. The gem maps have their own build and verify scripts (gem_1.0/blacksite/README.md:41,60). |
| 27 Rojo or a verified equivalent | PARTIAL | rokit.toml:3 pins rojo 7.4.4, but Rojo is not installed. The working path is tools/studio/sync.mjs (see section 4). |
| 27 Wally / StyLua / Selene / TestEZ | MISSING | None of them has a config file, and none is on PATH. |
| 28 Phase 1 (source control, tools, architecture, data, networking, menu, lobby) | PARTIAL | Networking exists for one weapon and one match (Net.luau:19-23). Source control, player data, menu and lobby are missing. |
| 28 Phase 2 (Blacksite TDM, FPS controller, combat, results, multiplayer verify) | PARTIAL | TDM rotation works (MatchSystem.luau:77,222-223). Results are an 8 s PostMatch with no rewards. Only solo-plus-bots runs were verified (README.md:239-241). |
| 29 QA scenarios | PARTIAL | Invalid shots were rejected in solo (README.md:234). Two-client gates are written down (README.md:152-166) but have not been run. Voting, rewards, crafting, purchases and persistence: not found. |
| 30 Deliverables | PARTIAL | Source, Blender scripts and environment exports exist. Weapon assets, automated test results, the performance report and a deploy checklist are missing. The asset and licence table (README.md:261-270) does not list the gem_1.0 arenas. |

## 2. Q1: layout migration and the rename

Current mapping to the brief's tree:

- `Systems/MatchSystem` becomes `Services/MatchService`.
- The `isCoreMode()` branches move into `GameModes/TeamDeathmatch` and `GameModes/CoreCapture`. The branches are at MatchSystem.luau:77,150,217,223, BotSystem.luau:199,407,496 and ArenaSystem.luau:115.
- `MapSystem` + `ArenaSystem` become `MapService`.
- `BlasterSystem` becomes `CombatService` + `WeaponService`.
- `CoreSystem` and `SwitchSystem` become mode- or map-specific modules, and later feed the ENV `InteractionService`.
- `BotSystem` becomes `BotService`.
- The client's `Controllers/` already matches. Moving HUD to `UI/` and Camera to `Camera/` is cosmetic.

Migration that keeps the match working at every step (run TDM on Blacksite and Core on Floodline after each one):

1. **Loader.** Replace the hard-coded ORDER (init.server.luau:11) with an ordered list of `{folder, name}` entries, so `Services/` and `Systems/` can coexist.
2. **Move with shims.** Move one module per commit to `Services/X`. Leave `Systems/MatchSystem.luau` behind as a one-line shim: `return require(script.Parent.Parent.Services.MatchService)`. Every system finds its siblings through `script.Parent.X` (for example BotSystem.luau:30-34), so the shims keep all requires valid. Delete the shims at the end.
3. **Config split.** Turn `Config.luau` into `Config/init.luau` plus sub-modules. `require(Shared.Config)` keeps working, and sync supports `init.luau` folders (project.mjs:8-12,33-36).
4. **GameMode interface.** Extract `{ teams, scoring, respawn, timers, victory, eligibleMaps, botGoal }` (brief 08). Move TDM out first, then Core.
5. **Team model.** Generalise the team model last, because it is the widest change. `TeamName = "Teal" | "Amber"` (Types.luau:4), the `ScoreTeal`/`ScoreAmber` state keys (State.luau:13-14) and the combatant filter (MapSystem.luau:137-146) all assume two teams. FFA and Gun Game need N sides or per-player scores.

**Rename Crosswire\* to Blackline\*:** yes, once, early, as one dedicated commit after the git baseline. What breaks:

- **Rojo containers.** `CrosswireShared/Server/Client` appear in default.project.json:7,13,21, in 19 `ReplicatedStorage.CrosswireShared` requires, and in the client's WaitForChild calls (init.client.luau:7-9).
- **Old containers stay behind.** sync.mjs only destroys the containers named in the project file (sync.mjs:54-55). After a rename, the old `CrosswireServer` stays in the place, and two server Scripts run every system twice. The rename commit must delete the legacy containers.
- **Hard-coded names in tools.** `BAKE_LUA` (sync.mjs:62), the kit-proxies folder names (kit-proxies.mjs:12) and `build/Crosswire.rbxlx` (build-place.mjs:11).
- **Studio-owned folders matched by name.** These are `ServerStorage.CrosswireArenas` (ArenaSystem.luau:131,136) and `CrosswireKit` (Config.luau:160). If the code is renamed but the place is not, ArenaSystem *creates an empty folder* and skips every arena with only a warning (ArenaSystem.luau:131-157), and skins stop binding. Put both names behind Config and rename them in Studio in the same step, or keep the old names.
- **Runtime names (safe to rename in code).** `CrosswireNet` (Net.luau:25), `CrosswireState` (State.luau:39), `CrosswireBots`/`Runtime`/`Dummies` (MapSystem.luau:95-97), the `CrosswireTeam` attribute, the `CrosswireDev` hook, and the `/cw*` chat aliases (DevCommands.luau:190-191).

## 3. Q2: git setup and repository sizes

Measured sizes:

| Item | Size |
|---|---|
| Whole tree | 1.8 GB |
| `gem_1.0/` | 1.8 GB |
| `gem_1.0/blacksite/export/` | 1007 MB |
| 471 `.glb` files | 1438 MB |
| 328 `.png` files | 379 MB (textures plus renders) |
| 6 `.blend` files | 7.4 MB |
| 2 `.blend1` files | 4.2 MB (already ignored) |
| 3 `.rbxl` + 2 `.rbxlx` | 1.8 MB |
| `src/` | 316 KB |
| `assets/` | 4.4 MB |
| `docs/` | 2.1 MB |

The largest single file is 41.7 MB (Blacksite_Kit_Site.glb). Nothing is over GitHub's 100 MB hard limit or its 50 MB warning. The gem exports and textures can be rebuilt from scripts: gem_1.0/blacksite/README.md:41-44, district09/README.md:15-19 and frostline/docs/MATERIALS.md:4. Only the Floodline kit is documented as byte-identical on rebuild (README.md:183).

- **Track:** `src/`, `tools/`, the project and toolchain files, every `*.md`, every `gem_1.0/*/scripts` and `common/gemkit`, the `.blend` files, `assets/kit/*.glb` (the current import source, about 4 MB), the manifests and layout JSON/Luau, the reference images (owner input), the source `.rbxl` files and `docs/` screenshots. That is roughly 25 MB, so **LFS is not needed**.
- **Ignore (add):** `gem_1.0/*/export*/`, `gem_1.0/*/textures/`, `gem_1.0/*/renders/` (copy the final renders into `docs/`), `__pycache__/` and `*.pyc` (8 such directories exist and are not ignored today), and `_scripts_backup_r*/`.
- **Add a `.gitattributes`:** `* text=auto eol=lf`, plus `binary` for `*.glb *.blend *.rbxl *.png *.jpg`.
- **If the owner wants the exports versioned anyway**, use LFS for `*.glb`/`*.png`. At about 1.8 GB that is beyond GitHub's free LFS tier (check the current limits).
- **Add an asset registry.** Uploaded Roblox asset IDs are recorded nowhere in the repo. Add `assets/registry.json`.

OneDrive and `.git` do not mix well. OneDrive syncs thousands of small object and lock files, which leads to `index.lock` races, `-PCNAME` conflict copies and cloud-only placeholders that git then reads. In order of preference:

1. Move the project out of OneDrive, for example to `C:\dev\blackline`. The Blender scripts find the repo root from `__file__`, and the Node tools resolve paths from `import.meta.url` (sync.mjs:16, build-place.mjs:10), so the move is safe.
2. Keep the working tree in OneDrive but put the git directory elsewhere: `git init --separate-git-dir=C:\dev\git\blackline.git`.
3. Whichever option is used, mark the folder "Always keep on this device".

Before the first commit, also save a local copy of the Team Create place. Arenas, imported meshes and lighting are Studio-owned (README.md:34,103) and exist nowhere else.

## 4. Q3: how tools/studio/sync.mjs works

1. **Finds Studio's MCP server.** It locates the newest `StudioMCP.exe` under `%LOCALAPPDATA%\Roblox\Versions` (mcp.mjs:8-18). It spawns it and speaks JSON-RPC over stdio, using `initialize` with protocol 2025-06-18 (mcp.mjs:61-69).
2. **Picks one Studio.** It calls `list_roblox_studios` and selects the only Studio or the one named by `--studio`. It **refuses unless that Studio is in Edit mode** (sync.mjs:69-80).
3. **Reads the project.** project.mjs builds an instance tree from each `$path` in default.project.json (project.mjs:51-65). Only `.luau`/`.lua`, `init*.luau` and directories are understood; everything else becomes a Folder (project.mjs:1-4,37-42). CRLF is normalised to LF (project.mjs:25).
4. **Installs each container.** For each owned container it generates a Luau installer that embeds every source as a level-safe long string (sync.mjs:24-36). It runs that installer through `execute_luau` in the Edit DataModel. The installer **destroys the old container and builds a fresh one** (sync.mjs:54-56).
5. **Optional flags.** `--bake` rebuilds the graybox (sync.mjs:61-65,88-90) and `--no-streaming` turns streaming off.

Limits compared with Rojo:

- **One-way, one-shot.** There is no watch mode and no two-way sync.
- **Destructive replace.** Instance identity is lost, and any Studio-side edit inside those containers is overwritten silently.
- **Only the code subset of the Rojo format.** No `.meta.json`, `$properties`, `.model.json`, JSON/CSV/txt, RunContext or attributes.
- **No sourcemap for luau-lsp.** Rojo can generate one.
- **One `execute_luau` call per container.** The size limit on that call is unknown, and 6.7k lines currently fit.
- **No stale-container cleanup.** This is the rename hazard in section 2.
- **Studio must be running with MCP enabled.**
- **Team Create behaviour is unverified.** I have not checked whether the change commits immediately to the collaborative place, or whether it clobbers a collaborator's open script drafts.

`tools/build-place.mjs` is the Rojo-free `rojo build`. It writes scripts only (build-place.mjs:18-29), and its output has never been opened (README.md:255). Recommendation: install Rokit and Rojo after the owner approves, and keep sync.mjs as the fallback. Before relying on it further, harden it: delete legacy containers, and add a `--dry-run` that prints a diff.

## 5. Q4: BotSystem reuse

**Reusable as is:**

- Bodies, animations, spawn shield and respawn (BotSystem.luau:131-297).
- Line-of-sight target acquisition with a reaction delay and aim jitter (339-391), which uses the server shot path, `BlasterSystem.npcFire` (390).
- PathfindingService movement with re-pathing and unstick (527-618).
- The TDM `huntGoal` (468-493), which needs only arena `Spawns`.

**New maps without nav data:** this works today. Paths are computed at runtime from collision (283, 537), so baked data is not needed. The risks are elsewhere:

- Agent radius 2 (83) in tight interiors.
- The doors and invisible collision shells in the imported maps (README.md:104).
- No PathfindingModifier or PathfindingLink (not found).

**Floodline-only code (blocks reuse):**

- The `HOLDS` coordinates (91-99) and X-mirroring (112-114).
- `onDeck`/`onPlatform` boxes (397-403).
- The fallback spawn (216).
- Switch logic (406-465).

**Mode-specific blockers:**

| Mode | Blocker |
|---|---|
| FFA | The roster loops over `{Teal, Amber}` (754). `enemiesOf` (318-329) and `MapSystem.combatants` (MapSystem.luau:137-146) only accept those two teams. |
| Domination / Hardpoint | `chooseGoal` (495-521) is a hard-coded if-chain. Zones need a mode-supplied `botGoal(bot)` plus map hint parts (tagged hold and zone points) in place of constants. |
| Gun Game | Ammo and cadence come from the global `Config.Blaster` (271, 376-386). Each bot needs a weapon from WeaponService. |

**Cost at 16 players:** each bot raycasts to every enemy at 10 Hz (345-358, 683). With 16 bots that is about 2,400 raycasts per second, plus a path recompute every 2.5 s per bot (556). Budget or stagger this before raising the cap.

**Verdict:** keep about 60% of it, and refactor it into `BotService` plus per-mode goal providers (size L).

## 6. Q5: testing

Nothing is automated today. The grep for TestEZ/Jest/`expect(` finds nothing; its only "describe" hits are `BotSystem.describe()`-style debug printers. The only automated checks are the headless Blender verifiers (verify_station_kit.py:107-196; gem_1.0/blacksite/README.md:60).

**Recommended runner: Studio over MCP, driven from Node.** Node and Studio are the only runtimes available here, and the systems call `game:GetService` and require `ReplicatedStorage.CrosswireShared` when they load (e.g. BotSystem.luau:20-29), so they can only run inside a Roblox DataModel.

- Add `tools/studio/test.mjs`, reusing `StudioMcp` (mcp.mjs:20-83).
- **Unit specs:** sync a `tests/` folder of `*.spec.luau` files into the place, then require and run them in Edit mode through `execute_luau`. Use a small in-house runner, or Jest Lua after checking its maintenance status (TestEZ, which the brief names, is no longer actively developed).
- **Scenario tests:** start Play and drive the existing `ServerStorage.CrosswireDev` hook (DevCommands.luau:208-219, Studio-only per :182). This scripts the playtest gates: `/cwbridge` then `/cwend`, `/cwkill` drop and return, and score checks.
- **Use a local test place, never the live Team Create place.** It exits non-zero on failure.
- **Node-only checks (no Studio needed):** every `require` target exists; `Config.Kit.Modules` matches `kit_manifest.json`.

Lune would allow pure-logic tests without Studio, but it would have to be installed, and it does not emulate the engine.

## 7. Q6: persistence, economy and analytics

Confirmed absent. Searching src, tools and gem_1.0 (Luau, Python and JS) finds zero hits for DataStore, MarketplaceService, ProcessReceipt, AnalyticsService, leaderstats, ProfileService, MemoryStore, MessagingService, TeleportService and BadgeService. The README's "Monetization" section is a plan with hook points only (README.md:272-274). Everything in brief sections 22 and 26 is new work.

## 8. Keep, refactor, build

**Keep as is:**
- The two-phase init/start lifecycle (init.server.luau:20-32, init.client.luau:21-33).
- Net (one remote declaration) and attribute State.
- Config.
- SkinBinder (queries stay out of the skins: SkinBinder.luau:284-288).
- KitCheck.
- The Blender build/verify pattern.
- The DevCommands hook.

**Refactor:**
- `init.server` ORDER into a loader. Size S.
- MatchSystem/ArenaSystem mode branches into GameModes. Size L.
- The two-team types and state into N sides. Size L.
- BotSystem goals, weapons and polling. Size L.
- sync.mjs cleanup and dry-run. Size S.

**Build new, in order:**

| # | Item | Size |
|---|---|---|
| 1 | Place backup + git + ignore/attributes | S |
| 2 | AGENTS/DEVELOPMENT/TASKS + per-asset checklist template | S |
| 3 | Toolchain (Rokit, Rojo, StyLua, Selene; owner approval) | S-M |
| 4 | Studio-MCP test harness + first specs | M |
| 5 | Rename commit | M |
| 6 | Services move with shims | M |
| 7 | GameMode framework (TDM, Core, then FFA) | L |
| 8 | PlayerDataService (session lock, schema v1, migrations, BindToClose, a mockable store) | L |
| 9 | BotService | L |
| 10 | Analytics wrapper | S-M |

## 9. Top risks

1. **No version control, inside OneDrive.** A bad sync or agent edit cannot be rolled back.
2. **The cloud place is the only copy of the arenas and imports.** sync.mjs replaces containers destructively, and a rename leaves duplicate server scripts running.
3. **Two teams are hard-wired** into Types, State, combatants, bots and the HUD, so FFA and Gun Game touch everything.
4. **Zero automated tests, and no two-client run yet.** The brief makes phase advancement depend on passing acceptance tests.
5. **Persistence starts from nothing**, which risks data loss. DataStores also need a published place with Studio API access enabled for testing.
6. **Scope mismatch.** Floodline's Core mode and Canal Ward are not in BLACKLINE's mode and map lists (brief section 08 and REACTIVE 8). The owner must decide what survives.
