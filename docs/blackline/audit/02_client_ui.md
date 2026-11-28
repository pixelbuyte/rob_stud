# Audit 02: client (input, camera, weapon feel, HUD, effects, audio)

Scope: everything under `src/client` (7 files, 1,789 lines), `src/shared/Config.luau`, compared against BLACKLINE FULL 04, 05, 10, 21 and 25, ENV 05 and 14, and sheets 07, 08, 09, 11 and 12. Paths are relative to the project root. Nothing in the project was changed.

## Headline

The client is a small, clean, single-weapon laser-tag client. Its useful parts are the two-phase controller lifecycle, unified fire/aim/reload input, server-acked ammo prediction, and a full in-match HUD. Almost everything the brief describes outside the match is missing: menus, lobby UI, settings, the shop, a weapon framework, arms with animation, and an audio mix. The HUD is a 645-line file that builds its instances in code and polls state 20 times a second. It should not become the model for an 11-screen menu suite.

## Current client map

| Module | Role | Evidence |
|---|---|---|
| `init.client.luau` | One LocalScript. It requires five controllers and runs `init()`, then `start()` on each | `init.client.luau:12-33` |
| `InputController` | Fire, aim and reload booleans for mouse, gamepad and touch, plus touch buttons | `InputController.luau:30-36, 87-125, 127-175` |
| `CameraController` | Locks first person, ADS FOV tween, pitch-only recoil | `CameraController.luau:22-63` |
| `BlasterController` | Procedural viewmodel, cadence, local raycast, ammo prediction, bob | `BlasterController.luau:59-97, 155-248` |
| `EffectsController` | Tracers, impacts, muzzle flash, remote shots, switch warnings | `EffectsController.luau:47-79, 92-286, 310-331` |
| `HudController` | Builds every HUD instance in code and updates them at 20 Hz | `HudController.luau:122-312, 490-620, 636-642` |
| `Util/Sfx` | Creates a new Sound for each call and cleans it up with Debris | `Sfx.luau:13-37` |

## Answers to the six questions

**1. Viewmodel.** There are no arms. The viewmodel is a weapon only: six anchored Parts (Body, Grip, Barrel, Tip, CoilR, CoilL), built in code at init (`BlasterController.luau:59-97`) and parented to the Camera. Each frame it is placed with `PivotTo`, lerped between two hard-coded CFrames, `HIP` and `AIM` (`:26-27`, `:239`). It is bound at `RenderPriority.Camera + 2` (`:293`). It has no mesh, no Animator and no animations. Other players see a different part-built `PulseBlaster`, welded to the hand on the server (`src/server/Systems/TeamSystem.luau:84-135`), and it moves only with the default avatar animations. The reference images (an AR gunsmith and a first-person pistol with gloved hands) call for a skinned arms rig with a Blender weapon mesh. That is new work.

**2. Movement and feel features.**

| Feature | Status | Evidence |
|---|---|---|
| Sprint | MISSING | Fixed `WalkSpeed` (`Config.luau:20`, `TeamSystem.luau:149`). Not found (searched for Sprint, Shift, WalkSpeed in src/client) |
| Crouch / slide | MISSING | not found (searched for Crouch, Slide, HipHeight) |
| Jump tuning | PARTIAL | `JumpPower = 50` only (`Config.luau:21`, `TeamSystem.luau:150-151`). No landing feel or jump-shot rules |
| ADS | PARTIAL | FOV changes from 75 to 55 and mouse sensitivity is scaled by 0.65 (`CameraController.luau:48-51`). The viewmodel lerps to `AIM` (`BlasterController.luau:227-239`). There are no sights, no ADS time per weapon, and no spread model |
| Reload animation | MISSING | Only a timer, a sound and the HUD bar (`BlasterController.luau:145-153`, `HudController.luau:617`) |
| Weapon switch / equip | MISSING | There is one weapon, and the Backpack CoreGui is disabled (`CameraController.luau:38-39`) |
| Inspect | MISSING | not found |
| Camera recoil | DONE (basic) | Pitch-only kick capped at 6° that recovers at 10°/s (`CameraController.luau:22-24, 57-63`). It has no yaw or pattern |
| Sway | PARTIAL | `sway` only scales the bob by movement speed (`BlasterController.luau:237`). There is no sway from mouse movement |
| Bob | DONE (basic) | `BlasterController.luau:235-238` |
| FOV setting | MISSING (constant) | `Config.luau:57-58`. Players cannot change it |
| Sensitivity settings | MISSING | The ADS multiplier is a constant (`Config.luau:59`). `MouseDeltaSensitivity` only affects the mouse, so gamepad and touch ADS are not slowed |

**3. Mobile and gamepad.**

- **Touch:** FIRE (96 px), an optional left FIRE, an AIM toggle and R buttons are built in code (`InputController.luau:87-125`). Moving and looking use Roblox's default thumbstick and camera drag.
- **Gamepad:** R2 fires, L2 aims, X reloads (`:144-149`), and the default PlayerModule handles movement and look. ButtonX ignores `gameProcessed`, so it would fire inside a focused menu (`:149`).
- **How input is abstracted:** as a set of module-level booleans behind `isFiring()` and `isAiming()`, plus two Signals. There is no action map, no rebinding, no tracking of the last input type, and no ContextActionService.
- **Touch detection is inconsistent:**
  - `InputController` checks `TouchEnabled` (`:172`).
  - The HUD checks `TouchEnabled and not KeyboardEnabled`, and only once, at build time (`HudController.luau:123`).
  - A touch laptop therefore gets touch buttons with the desktop HUD layout.
- **What controller menu navigation needs:**
  - every selectable control set as `Selectable`
  - `GuiService.SelectedObject` set when each screen opens
  - explicit `NextSelectionUp/Down/Left/Right` on grids (the shop, attachment rails)
  - `SelectionGroup` on panels
  - a global B/Back binding through ContextActionService that pops the router
  - shoulder buttons for tab switching
  - the right stick for orbiting the 3D preview

  None of these exist today: not found (searched for GuiService, SelectedObject, ContextActionService).

**4. UI construction and the recommended approach.** The HUD is built entirely in code with a `new(className, props, parent)` helper (`HudController.luau:63-72`). Element handles are kept in an untyped `refs` table (`:56`), and one `update()` function rewrites every label from `State` attributes 20 times a second (`:490-620`, `:636-642`). This works for one HUD, but it mixes layout, state reading, formatting and animation in one function, and it cannot be tested outside a running client.

**Pick: React-lua (`jsdotlua/react` + `react-roblox`, from Wally) for every menu screen, with one plain-Luau store.**

- **Why React over the alternatives:**
  - It is the framework Roblox's own app UI is built on, and it is the most widely used UI framework on the platform.
  - Its component, hook and context model is the pattern an agent writes most reliably.
  - It handles keyed lists (shop grids, cart rows, recipe lists) and conditional screens well, without hand-written diffing.
  - Fusion is a reasonable choice too, but its breaking changes from 0.2 to 0.3 make agent-written code fragile.
  - Plain instances would mean re-creating `refs`/`update()` eleven times.
- **Store:** `src/client/UI/Store.luau` holds an immutable state table (profile, currencies, inventory, loadouts, cart, settings, router stack). It has pure action functions and a `useStore(selector)` hook. Server pushes come in through one Net channel and are applied as actions.
- **Router:** a stack of screen ids, with screens registered in a table: `Main → Armory → Gunsmith(weaponId)`. `push`, `pop` and `replace` are the only navigation calls. Back (Esc, B, or a touch back arrow) pops. The camera and input "mode" (`Menu`, `Lobby`, `Match`) is derived from the top screen. This matters because `CameraController` currently forces `LockFirstPerson` and hides the mouse at init and on every change (`CameraController.luau:33-36, 52-56`), which would fight any menu.
- **Components:**
  - A design-token module provides the charcoal, gray, white and orange palette, a type scale and spacing.
  - About 15 primitives: Button, Tab, Card, PriceTag, CurrencyChip, StatBar (before/after), Slot, Modal, Toast, Grid, ViewportPreview, and others.
  - Screens compose those primitives only.
  - `ViewportPreview` wraps a ViewportFrame with a WorldModel, an orbit camera and zoom, and is shared by Gunsmith, Item Details, Loadout and Shop.
- **Testability:**
  - Selectors, cart totals, owned-item validation, stat deltas and formatters live in pure modules with no Instances. They can run under Lune in CI.
  - Components are mounted into a detached Folder under `jsdotlua/jest` in Studio, as smoke tests.
- **The in-match HUD stays plain instances.** It is hot-path code and already works. Refactor it into small imperative widgets that subscribe to the same store, so it is event-driven instead of polled.
- **Cost:** this adds Wally to `rokit.toml` and a `Packages` mapping in `default.project.json`. This is a toolchain decision the owner should approve.

**5. Effects pooling and budget.** Nothing is pooled. Every effect is created with `Instance.new` and removed with Debris or Tween (`EffectsController.luau:27-79`, `Sfx.luau:18-35`). There are no ParticleEmitters, Beams or Trails: not found (searched for ParticleEmitter, Beam, Trail).

| Event | New instances | Other allocation |
|---|---|---|
| Own shot | Tracer Part, Impact Part, Muzzle Part + PointLight, Sound = **5** | 2 Tweens, a new `RaycastParams`, and an exclusion table rebuilt from every player and bot (`BlasterController.luau:106-143`) |
| Remote shot (within 140 studs) | 2 Parts, Attachment + Sound = **4** | 2 Tweens (`EffectsController.luau:311-323`) |
| Hit confirm | 1 Sound | (`HudController.luau:349`) |

- **Worst case in 4v4 with continuous fire:** 42 remote and 6 own shots per second is about **200 instance creations per second**. Because 3D sounds live 4 s (`Sfx.luau:31`), up to about 170 Sound+Attachment pairs exist at once.
- At the brief's 16 players, this roughly doubles.
- Own misses also draw an impact spark in mid-air at the 300-stud range limit (`BlasterController.luau:180, 199`).
- Warning flashes use `task.wait(1/30)` loops (`EffectsController.luau:103-111, 115-123, 160-180`).

**6. Audio.**

- There are 11 entries in `Config.Sounds` (`Config.luau:142-154`). All are `rbxasset://sounds/` files that ship with the Roblox client, and they are pitch-shifted to sound different:
  - `volume_slider.ogg` is used 6 times.
  - `impact_explosion_03.mp3` is used 4 times.
  - `action_footsteps_plastic.mp3` and `impact_water.mp3` are used once each.
- The README lists them as Roblox platform placeholders (`README.md:261-270`).
- `Splash` is defined but never played (Sfx.play call sites: `BlasterController.luau:152, 203, 213`; `EffectsController.luau:129, 236, 241, 284, 321`; `HudController.luau:349, 431`).
- There are no uploaded asset ids, no SoundGroups, no music, no ambience, no announcer and no UI sounds.
- Footsteps are Roblox's default character sounds.

## Brief requirements

| Req | Status | Note / evidence |
|---|---|---|
| FULL 04: main menu with 11 entries, level/XP/currencies, 3D background | MISSING | not found (searched for Menu, ViewportFrame in src/client) |
| FULL 04: charcoal/gray/white/orange palette | CONFLICT | Neon teal/amber laser-tag palette (`Config.luau:109-137`). Amber team orange will clash with an orange UI accent |
| FULL 04: touch and controller navigation | PARTIAL | Touch layout exists for the HUD only (`HudController.luau:123-288`). No controller navigation |
| FULL 05: lobby UI (deploy terminal, inspection, shop terminal) | MISSING | The client spawns straight into a match camera (`CameraController.luau:33-36`) |
| FULL 10: viewmodel, movement and handling | PARTIAL | See question 2 |
| FULL 10: controller and mobile aim assist | MISSING | not found (searched for assist, magnet, friction) |
| FULL 21: weapon sound families, reload, UI sounds, countdown, victory/defeat, announcer, footsteps by surface | MISSING or PARTIAL | Placeholders only. Victory is a text banner (`HudController.luau:523-536`); objective callouts are toasts (`:423-450`) |
| FULL 21: separate music, dialogue, effects and UI volume | MISSING | No SoundGroups |
| FULL 25: 13 settings, saved | MISSING | No settings UI or persistence. FOV and ADS sensitivity are constants (`Config.luau:57-59`); the crosshair is fixed (`HudController.luau:172-187`) |
| FULL 25: not by colour alone | PARTIAL | Teams also use ▲ and ◆ symbols (`Config.luau:115, 123`; `HudController.luau:144-145, 382-386`). Low HP and ammo are shown by colour only (`:609, :616`) |
| ENV 05: impacts by surface, pooled, lifetime caps, decals | MISSING | One neon ball for every surface (`EffectsController.luau:62-69`) |
| ENV 14: footsteps, landing, inspect, hand animations, optional camera feedback | MISSING | Only the recoil kick exists, and it cannot be turned off |
| Sheets 07, 08, 09, 11, 12: shop, item details, cart, crafting, loadout | MISSING | No inventory or economy on the client (`Net.luau:5-14` lists combat remotes only) |
| FULL 23/24: no polling loops, optimized UI updates | CONFLICT | The 20 Hz full-HUD poll (`HudController.luau:636-642`) and task.wait flash loops |

## Keep, refactor, build

**Keep as is:**

- the `init`/`start` lifecycle (`init.client.luau`)
- the sequence-acked ammo prediction (`BlasterController.luau:43-45, 275-286`)
- the CanQuery-off FX folder that is excluded from shot queries
- the unreliable `ShotFx` fan-out that skips the shooter (`BlasterSystem.luau:264-271`)
- damage direction and kill feed logic

**Refactor:**

- `InputController`: turn it into an action map (Fire, Aim, Reload, Sprint, Crouch, Switch, Inspect, Back, and others) with rebinding, last-input-type tracking and per-device layouts.
- `CameraController`: turn it into a mode state machine (Menu, Lobby, Match) with a spring-based recoil/sway/shake module that respects reduced-motion settings.
- `BlasterController`: split it into a `WeaponClient` driven by weapon definitions and a `Viewmodel` (arms rig and animation states). This removes the hard-coded `Config.Blaster` values.
- `Sfx`: turn it into an AudioService with SoundGroups and pooled Sound voices.
- `EffectsController`: move it onto a pool and a per-material impact table.
- `HudController`: split it into widgets that subscribe to the store.

## Order and size

1. Client skeleton: store, router, camera/input modes, settings model. **M**
2. Input action map, rebinding, gamepad menu navigation primitives. **M**
3. Add React-lua via Wally; design tokens and primitives; main menu, settings, results and map vote screens. **L**
4. Weapon client framework, procedural feel module, viewmodel arms with equip, reload and inspect states (needs Blender rig and animation uploads). **XL**
5. Sprint, crouch, slide and jump tuning, with server-side speed validation updated (`Config.luau:76-79`). **L**
6. Effects pool, surface impacts and decals, AudioService mix, placeholder-to-original audio swap. **L**
7. Armory, gunsmith with ViewportPreview, loadouts. **XL**
8. Shop home, item details, cart (Robux through official prompts only), crafting, career, missions. **XL**
9. Port the HUD to store-driven widgets; add accessibility settings and a mobile HUD editor. **M**

## Top risks

- Arms rigs and animations have to be uploaded to the owner's account or group before they can play. An agent cannot finish this without Studio and the owner's credentials.
- Without a framework and store chosen up front, the menu suite will copy the HudController pattern 11 times.
- Mobile performance: unpooled effects at 16 players, plus several live ViewportFrames, could break the 30 FPS mobile target.
- Sprint and slide will collide with the server's Core carrier speed checks and cause false rejections.
- Controller navigation and touch-hybrid detection are easy to get subtly wrong, and they need real-device testing.
- Original audio and announcer lines depend on a licensed generation tool and on asset moderation.
