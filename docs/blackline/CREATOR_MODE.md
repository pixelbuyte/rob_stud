# CREATOR MODE // BLACKLINE: implementation contract

Status: contract for 8 packages working in parallel on disjoint files (branch `claude/l1-creator-mode`, base `5760971`).
Owner decisions D1-D24 are fixed: implement them and do not re-argue them. Line numbers refer to `5760971`. If a line has moved, find the function by its name.

Reading guide: section 1 says who owns what. Sections 2-4 are the shared contract (remotes, attributes, handler API, client APIs). Section 5 lists every edit to an existing ("quiet") file. Section 6 is the full tuning table. Section 7 holds the integrator's hunks. Section 8 is the test plan. Section 9 lists known risks.

---

## 0. Rules every package follows

- `--!strict` is the first line of every new file. Tabs. Repo style (see `AGENTS.md`, `CLAUDE.md`).
- Systems and controllers are ModuleScripts with `init()` / `start()`. Creator handlers (`src/server/Creator/*`) are NOT in the server ORDER. `CreatorSystem` loads them (section 3.4).
- Every tuning number lives in `src/shared/CreatorConfig.luau` (section 6). Do not scatter numbers in logic. Presentation-only constants (paddings, font sizes) may stay local, as `Preview.luau` does.
- Remotes go only through `src/shared/Net.luau` (`Net.event` / `Net.unreliable`). The only new remotes are `CreatorToggle`, `CreatorAction` and `CreatorFx`. Do not add `CreatorAim`.
- The server owns every result. On every remote call it re-checks authorization, validates every argument (type, finite, enum membership, range, instance ancestry, distance and LOS where relevant) and applies a rate limit. It never trusts a client flag or attribute that the client could have written.
- Signals: `Shared.Util.Signal` (`Signal.new()`, `:Connect(fn)` returns a **disconnect function** `() -> ()`, `:Fire(...)`).
- Clean up on respawn, leave and match reset: disconnect, destroy, no leaks. Use one "maid" table of connections and instances per player or per screen.
- Art: original designs only. Domain = black-glass obelisk with crimson slash arcs and a cyan ally dome. No anime look-alikes, no religious symbols (no torii, shrines, kanji, crosses), no realistic explosives (detonations are stylized energy bursts), no brand marks.
- Phone: every ability has a touch button. Minimum target 44 px, combat buttons 56 px. Add gamepad support where it is cheap.
- Performance: cap every count (parts, projectiles, FX, creatures, debris). Pool FX or use `Debris`. Only one animated ViewportFrame may exist at a time.
- No Robux, no developer products, no purchase prompts anywhere (D23).
- Phones are landscape-locked (`src/first`).
- `src/server/Creator/` is a new Folder under `ServerScriptService.CrosswireServer`. Rojo maps it automatically because `src/server` is a directory mapping.

---

## 1. Packages, ownership, modules, order

### 1.1 Packages and file ownership (verbatim from the brief)

- **core**: Core: permissions, creator system, gate, config, catalog, client API, reward gates
  - NEW: src/server/Creator/Gate.luau, src/server/Systems/Permissions.luau, src/server/Systems/CreatorSystem.luau, src/server/Creator/QuickTests.luau, src/shared/CreatorConfig.luau, src/shared/CreatorCatalog.luau, src/client/UI/CreatorClient.luau.
  - QUIET EDITS: src/server/Systems/RewardSystem.luau, StatsSystem.luau, ContractSystem.luau, AchievementSystem.luau, MasterySystem.luau, SeasonSystem.luau (Gate checks), DevCommands.luau (export dummy helpers only).
  - CreatorSystem: authorization on every call, rate limits, toggle/action routing to handler modules (Creator/Movement, Targeting, Domain, BuildingCut, HandCombat, Equip, Creatures, QuickTests) via the handler API in the spec, Enable All/Disable All, attribute replication, session policy + Gate updates + test-session FlowNotice, an audit log (print + bounded in-memory list), cleanup on PlayerRemoving/CharacterRemoving and match reset, and policy helpers (canAffect(creator, targetModel)) exposed to handlers.
  - CreatorClient: the client-side API used by all client packages (toggle(id,on), action(id,...), isOn(id), Changed signal, target selection get/set + TargetChanged, freeze seconds, ability press/bind registry so HUD buttons and keys share handlers).
  - CreatorConfig holds ALL tuning for every package (the spec lists the keys).
  - CreatorCatalog lists creator-only shop items with id, name, description, category, previewKind, toggleId/actionId, stat lines.
- **movement**: Movement: fly, speed, super jump, dodge, hotkeys
  - NEW: src/server/Creator/Movement.luau, src/client/Controllers/CreatorController.luau.
  - QUIET EDITS: src/client/Controllers/WeaponController.luau (speed multiplier only), src/server/Systems/MeleeAbilitySystem.luau (export dash helper / cooldown scale for NoCooldowns), src/server/Systems/CoreSystem.luau (creator exemption).
  - Client CreatorController: watches CreatorMode/Creator_* attributes; fly (LinearVelocity + AlignOrientation, camera-relative, ascend/descend via ContextActionService and CreatorClient ability presses), super speed, dodge dash with client feel + CreatorAction Dodge; mounts/unmounts CreatorHud (src/client/UI/CreatorHud.luau API from the spec) and opens CreatorScreen with the backquote key; cleans up on respawn.
  - Server Movement handler: jump power on toggle/respawn, speed clamp, dodge cooldown + i-frames attribute, NoCooldowns hook, exemptions.
- **targeting**: Targeting: goggles, freeze, detonate, track, betrayal, one-shot, shielded
  - NEW: src/server/Creator/Targeting.luau, src/client/Controllers/GogglesController.luau.
  - QUIET EDITS: src/server/Systems/StatusSystem.luau (Frozen), src/server/Systems/BotSystem.luau (betrayal + frozen bots), src/server/Systems/WeaponSystem.luau (setDamageModifier hook incl. bypass of down/armor, frozen shooters refused, betrayed bots' shot params, plus any read-only getters the equip package needs per the spec), src/client/Controllers/CameraController.luau (setZoomOverride + multiplexed cinematic source).
  - Server Targeting handler: Freeze/Detonate/Track validation (target alive combatant, range, LOS, policy), Betrayal toggle, OneShot + Shielded + dodge i-frames through the damage modifier.
  - Client GogglesController: zoom presets, cyberpunk scan overlay, target lock, FREEZE/DETONATE/TRACK buttons (touch + keys), writes CreatorClient target.
- **domain**: Severance Field domain, burst skill, building cuts, creator FX
  - NEW: src/server/Creator/Domain.luau (DomainCast + Burst), src/server/Creator/BuildingCut.luau (Slash + Restore + cut API used by Domain/Burst), src/shared/Util/PlaneSplit.luau, src/client/Controllers/CreatorFx.luau (all CreatorFx visuals: domain obelisk/slash rings/arcs/ally dome, cut sparks and glowing cut faces, burst, freeze shell, detonate glyph and burst, track marker, hand projectile tracers if server broadcasts them).
  - QUIET EDITS: src/server/Systems/MatchSystem.luau (a reset signal/hook so BuildingCut and CreatorSystem can restore on world reset).
  - Implement D8, D9 and the Burst skill (explosion around the caster: enemy-only damage per policy, knockback, wakes props and damages pre-fractured walls through the existing Environment APIs, cuts nothing). PlaneSplit pure module must be Lune-testable without Roblox globals beyond Vector3/CFrame (use @lune/roblox types). Client FX pooled, capped, quality-scaled on phones.
- **hands**: First-person hand combat and hand-fired rounds
  - NEW: src/server/Creator/HandCombat.luau, src/client/Controllers/HandCombatController.luau.
  - QUIET EDITS: src/client/Controllers/ViewmodelController.luau (hooks to hide the held weapon and to render/drive procedural arms; reuse newArm/placeArm/swingPose ideas).
  - Implement D16 end to end: combo timing windows, client prediction feel (arm animation, camera kick), server validation and damage, projectile stepping with caps, mobile PUNCH / HAND SHOT buttons through CreatorClient, blocking normal weapon fire while HandCombat is on (via an integrator request if it needs WeaponController changes beyond your files).
- **shop**: Shop stats button, stats pop-up, in-action previews, creator shop
  - NEW: src/shared/ItemStats.luau (pure), src/client/UI/StatsPopup.luau, src/client/UI/ActionPreview.luau, src/client/Controllers/ShopExtras.luau, src/client/UI/CreatorShop.luau.
  - Implement D18 exactly with the overlay approach (no edits to Storefront.luau / ShopScreen.luau / Preview.luau / Kit.luau). Read those files to learn instance names and layout coordinates so the STATS button sits top-right of the details panel and the IN ACTION / STATS / EQUIP NOW row sits under the 3D stage without covering existing controls.
  - ItemStats must be pure (requires only shared data modules) and return exact numbers from Weapons/Registry, Powers, Gadgets, Config (magazine override), PortWildlife and CreatorCatalog.
  - ActionPreview: one active animated viewport; creature loops via PortMotion/CompanionClips if present; sword power demos via the existing Preview demo kinds if usable; procedural loops for creator abilities; 2D glow overlay for eyes. Compact layout on touch.
- **equip**: Instant equip for all, creature spawns for tests, eye restore
  - NEW: src/server/Creator/Equip.luau (EquipNow handler for creators), src/server/Creator/Creatures.luau (SpawnCreature/ClearCreatures), src/shared/Util/EyeRestore.luau.
  - QUIET EDITS: src/server/Systems/LoadoutSystem.luau (D17 rules for everyone + selectNow for creators + per-life ammo memory), src/client/Controllers/LoadoutController.luau (labels), src/server/Map/RoofGnawerModel.luau (D21a).
  - Implement D17 (all players), D21 (a, b), D22. For ammo memory you may need WeaponSystem getters/setters: the targeting package owns WeaponSystem; use exactly the getter/setter names the spec defines and list them in integrator_requests if missing.
- **console**: Cyberpunk creator console and mobile ability bar
  - NEW: src/client/Screens/CreatorScreen.luau, src/client/UI/CreatorHud.luau.
  - Implement D19 and D20 using Kit (read src/client/UI/Kit.luau and SettingsScreen toggle rows), driven entirely by CreatorClient and CreatorConfig/CreatorCatalog (no direct remotes). Target info panel reads CreatorClient target. Ensure both work on touch (compact layout, 44-56 px targets, safe areas) and with gamepad selection where cheap.
- **integrator**: src/shared/Net.luau, src/server/init.server.luau, src/client/init.client.luau, src/shared/Config.luau (GrantKinds only), src/server/Systems/OwnerPerks.luau (default kinds only), src/shared/PortFauna.luau (EyeRestore call only).

**Spec additions to ownership (decided here so that every file still has exactly one owner):**
- **A1.** movement also owns the HandCombat fire and aim gate inside `WeaponController.luau` (section 5.2). The hands package must not edit WeaponController.
- **A2.** integrator also writes the new file `tools/blackline/creator-smoke.luau` (section 8.1) after the merge. Before the merge, each package checks its own pure module with a scratch script in the scratchpad. That script is not committed.
- **A3.** Nobody edits these hot files: `ShopSystem.luau`, `Storefront.luau`, `ShopScreen.luau`, `Preview.luau`, `Kit.luau`, `SessionSystem.luau`, `PortWildlifeSystem.luau`, `GadgetSystem.luau`, `HudController.luau`, `ControlsController.luau`. Their known gaps are listed in section 9.

### 1.2 Module map (path -> Roblox location)

| Path | Instance | Package | Kind |
|---|---|---|---|
| src/shared/CreatorConfig.luau | ReplicatedStorage.CrosswireShared.CreatorConfig | core | data |
| src/shared/CreatorCatalog.luau | CrosswireShared.CreatorCatalog | core | data + lookups |
| src/shared/ItemStats.luau | CrosswireShared.ItemStats | shop | pure |
| src/shared/Util/PlaneSplit.luau | CrosswireShared.Util.PlaneSplit | domain | pure |
| src/shared/Util/EyeRestore.luau | CrosswireShared.Util.EyeRestore | equip | instance helper |
| src/server/Systems/Permissions.luau | CrosswireServer.Systems.Permissions | core | system (ORDER) |
| src/server/Systems/CreatorSystem.luau | CrosswireServer.Systems.CreatorSystem | core | system (ORDER) |
| src/server/Creator/Gate.luau | CrosswireServer.Creator.Gate | core | dependency-free |
| src/server/Creator/QuickTests.luau | CrosswireServer.Creator.QuickTests | core | handler |
| src/server/Creator/Movement.luau | CrosswireServer.Creator.Movement | movement | handler |
| src/server/Creator/Targeting.luau | CrosswireServer.Creator.Targeting | targeting | handler |
| src/server/Creator/Domain.luau | CrosswireServer.Creator.Domain | domain | handler |
| src/server/Creator/BuildingCut.luau | CrosswireServer.Creator.BuildingCut | domain | handler + cut API |
| src/server/Creator/HandCombat.luau | CrosswireServer.Creator.HandCombat | hands | handler |
| src/server/Creator/Equip.luau | CrosswireServer.Creator.Equip | equip | handler |
| src/server/Creator/Creatures.luau | CrosswireServer.Creator.Creatures | equip | handler |
| src/client/UI/CreatorClient.luau | CrosswireClient.UI.CreatorClient | core | client library |
| src/client/UI/CreatorHud.luau | CrosswireClient.UI.CreatorHud | console | UI module |
| src/client/Screens/CreatorScreen.luau | CrosswireClient.Screens.CreatorScreen | console | UI module |
| src/client/UI/StatsPopup.luau | CrosswireClient.UI.StatsPopup | shop | UI module |
| src/client/UI/ActionPreview.luau | CrosswireClient.UI.ActionPreview | shop | UI module |
| src/client/UI/CreatorShop.luau | CrosswireClient.UI.CreatorShop | shop | UI module |
| src/client/Controllers/CreatorController.luau | CrosswireClient.Controllers.CreatorController | movement | controller (ORDER) |
| src/client/Controllers/GogglesController.luau | Controllers.GogglesController | targeting | controller (ORDER) |
| src/client/Controllers/HandCombatController.luau | Controllers.HandCombatController | hands | controller (ORDER) |
| src/client/Controllers/CreatorFx.luau | Controllers.CreatorFx | domain | controller (ORDER) |
| src/client/Controllers/ShopExtras.luau | Controllers.ShopExtras | shop | controller (ORDER) |

### 1.3 Allowed requires (no cycles)

Server:
- `Gate`: requires nothing and uses no services. It is pure state.
- `Permissions`: `Players`, `RunService`, `Shared.CreatorConfig`, `Shared.Util.Signal`. Nothing from Systems.
- Quiet systems (Reward, Stats, Contract, Achievement, Mastery, Season, Match, Core) may require `script.Parent.Parent.Creator.Gate` and (`CoreSystem` only) `script.Parent.Permissions`. **They never require CreatorSystem or any other Creator handler.**
- `CreatorSystem`: requires Net, CreatorConfig, CreatorCatalog, Signal, Validate, TeamUtil, State, Permissions, Gate, WeaponSystem, StatusSystem, BotSystem, MapSystem, TeamSystem, MatchSystem, Environment (`script.Parent.Parent.Environment.Environment`). It loads handlers with `script.Parent.Parent.Creator:FindFirstChild(name)`.
- Handlers: receive `ctx` (section 3.3). A handler may require shared modules, the server systems named in its own section, and modules of its own package (Domain may require BuildingCut). **A handler never requires CreatorSystem and never requires another package's handler.**
- `WeaponSystem`, `BotSystem`, `StatusSystem` read creator state through instance attributes (`FrozenUntil`, `Betrayed`, ...) or through hooks that Targeting registers. They require nothing from Creator.

Client:
- `CreatorClient`: requires Net, CreatorConfig, CreatorCatalog, Signal, Players. It requires no controller and no screen.
- `CreatorHud`, `CreatorScreen`, `CreatorShop`, `StatsPopup`, `ActionPreview`: Kit, CreatorClient, CreatorConfig, CreatorCatalog, ItemStats (and the modules named in their own sections). They do not require controllers. Exception: CreatorScreen and CreatorHud may read `FlowController.view()`, which is a read-only call.
- Controllers may require CreatorClient, UI modules, and the existing controllers named in their section. **No existing controller requires a creator module**, except through the quiet hooks listed in section 5.

### 1.4 Init / start order

Server (`init.server.luau`, section 7.2):
- `Permissions` is inserted just before `OwnerPerks`. This puts it before OwnerPerks, SessionSystem and DevCommands.
- `CreatorSystem` is inserted just before `DevCommands`. It comes after WeaponSystem, StatusSystem, BotSystem, LoadoutSystem, RewardSystem, MatchSystem, BellvineSystem and RoofGnawerSystem.
- `CreatorSystem.init()` loads and calls `Handler.init(ctx)` for each handler in this fixed order: `Movement, Targeting, Domain, BuildingCut, HandCombat, Equip, Creatures, QuickTests`.
- `CreatorSystem.start()` calls `Handler.start?(ctx)` in the same order. It runs in `task.spawn` like every system start.

Client (`init.client.luau`, section 7.3): `CreatorController, GogglesController, HandCombatController, CreatorFx, ShopExtras` are appended after `RoofGnawerController`.
- `CreatorClient.ensure()` is idempotent. Every creator controller calls it first in `init()`.

---

## 2. Network contract

### 2.1 Remotes (D5)

| Name | Direction | Reliable | Arguments |
|---|---|---|---|
| `CreatorToggle` | client -> server | yes | `(toggleId: string, on: boolean)` |
| `CreatorAction` | client -> server | yes | `(actionId: string, a: any?, b: any?, c: any?)` |
| `CreatorFx` | server -> clients | yes | `(kind: string, ...)` (section 2.6) |

`CreatorAim` is not added. Feedback to the creator goes through the existing `FlowNotice` event: `FireClient(player, kind, text)`. Kinds are listed in 2.5.

### 2.2 CreatorToggle validation (server, CreatorSystem.onToggle)

Checks run in this order. The first failure ends the call.
1. `typeof(toggleId) == "string"` and `#toggleId <= Remote.MaxIdLength`, and `typeof(on) == "boolean"`. Otherwise: drop silently and audit "bad args".
2. Rate limit: no more than `Remote.TogglesPerSecond` per player in a 1 s window. Otherwise drop silently.
3. `Permissions.isAuthorized(player)`. Otherwise: audit "denied" (at most once per `Remote.DeniedLogSeconds`), no notice.
4. Session gate: if `Permissions.sessionKind() == "Public"` and not `CreatorConfig.AllowPublicServers`, refuse with `CreatorError` `Notices.NotAllowedHere`.
5. `toggleId` must be one of:
   - `"CreatorMode"`, the master switch. Sets `CreatorMode`. Off runs Disable All.
   - `"All"`, which is ENABLE ALL or DISABLE ALL according to `on`.
   - One id from `CreatorConfig.ToggleIds`. Any other value: drop and audit.
6. For anything except `"CreatorMode"`: the player's `CreatorMode` attribute must be true, else `CreatorError` `Notices.NeedsMode`.
7. Apply the change:
   - Set the attribute `Creator_<id>`.
   - Call `handler.onToggle(player, id, on)` in `pcall`. If the handler errors, revert the attribute, audit "error" and send `CreatorError`.
   - When `on`, call `noteUse(player)` (section 3.2).

ENABLE ALL turns on every id in `ToggleIds` in list order. DISABLE ALL turns them off in reverse order, then calls `handler.clearPlayer(player, "DisableAll")` on every handler. Turning `CreatorMode` off runs DISABLE ALL and then sets `CreatorMode=false`.

### 2.3 Toggle ids (D7) and owners

| Toggle | Owner handler | Server effect | Client effect |
|---|---|---|---|
| Fly | Movement | gate only; Core speed check exempt | CreatorController fly |
| SuperSpeed | Movement | `Creator_SpeedMul` clamp | WeaponController WalkSpeed x mul |
| SuperJump | Movement | JumpPower x `Jump.Multiplier` now and on respawn | - |
| Dodge | Movement | enables action `Dodge` | HUD DODGE, key |
| OneShot | Targeting | damage modifier: creator hits = `OneShot.Damage`, bypass | - |
| Goggles | Targeting | none (attribute only) | GogglesController overlay |
| Betrayal | Targeting | opposing bots get `Betrayed=true` | - |
| Domain | Domain | enables action `DomainCast` | HUD DOMAIN |
| BuildingSlash | BuildingCut | enables action `Slash` | HUD SLASH |
| HandCombat | HandCombat | enables `Punch` / `HandShot` | arms, HUD PUNCH / HAND SHOT, fire gate |
| OverloadBurst | Domain | enables action `Burst` | HUD BURST |
| NoCooldowns | Movement | melee power cooldown scale 0; creator action cooldowns x `NoCooldownsScale` | - |
| Shielded | Targeting | damage modifier returns 0 for this creator as victim | shield shimmer (CreatorFx) |

### 2.4 Action ids (D7), argument schema and validation

CreatorSystem runs the generic checks first:
1. `actionId` is a string of at most `MaxIdLength` and is in `ActionIds`.
2. Rate limit: no more than `Remote.ActionsPerSecond` per player in 1 s.
3. Authorized.
4. Session gate.
5. `CreatorMode` is true.
6. If `ActionRequires[actionId]` is set, that toggle is on. Otherwise `CreatorError` `Notices.NeedsToggle`.
7. Argument schema, below. Arguments not in the schema must be `nil`, otherwise the call is dropped.
8. Per-action cooldown `Cooldowns[actionId]`, through `ctx.cooldownReady`. A failure here is silent.

Then the call goes to the owner handler: `onAction(player, id, a, b, c) -> (ok, err?)`. If `not ok and err`, the creator gets `CreatorError err`, throttled to one notice per `Remote.NoticeMinGapSeconds`. If `ok` and the action is not in `SettingActions`, `noteUse(player)` runs.

Schema types:
- `model`: `typeof == "Instance"`, `IsA("Model")`, `IsDescendantOf(workspace)`.
- `vec`: a finite `Vector3` (`Validate.finiteVector3`).
- `dir`: a finite `Vector3` with magnitude in `[Remote.DirectionMinMagnitude, Remote.DirectionMaxMagnitude]`. It is unitized before the handler sees it.
- `num`: `Validate.finiteNumber`.
- `int`: `num` that is also a whole number.
- `str`: a string of at most `MaxIdLength`.

| Action | a | b | c | Owner | Requires toggle | Handler-side validation |
|---|---|---|---|---|---|---|
| Freeze | model | int? | - | Targeting | - | `ctx.validateTarget(p, a, Target.MaxRangeStuds, true)`. `b` must be in `Freeze.Choices`, else `Creator_FreezeSeconds` is used. |
| Detonate | model | - | - | Targeting | - | validateTarget (range, LOS, policy) |
| Track | model | - | - | Targeting | - | validateTarget |
| DomainCast | - | - | - | Domain | Domain | caster alive; one domain per caster |
| Slash | vec (origin) | dir | num? (roll) | BuildingCut | BuildingSlash | `origin` within `Remote.OriginToleranceStuds` of the server head position; `c` is the blade roll in radians (`Slash.Angles`), clamped to [-pi, pi], 0 when missing (TRUE_SLASH.md 2) |
| Burst | - | - | - | Domain | OverloadBurst | caster alive |
| Punch | dir | int (1..4) | - | HandCombat | HandCombat | combo index must be the expected next index or 1; reach, cone and aim tolerance as in section 3.6.5 |
| HandShot | vec (origin) | dir | - | HandCombat | HandCombat | origin tolerance; `HandCombat.Shot.PerSecond` rate; live-projectile caps |
| Dodge | dir | - | - | Movement | Dodge | `dir` is flattened to horizontal (Y = 0) and must still have magnitude >= 0.5; alive; not frozen |
| EquipNow | str (slot) | str (itemId) | - | Equip | - | slot in `Primary, Secondary, Melee, Gadget1, Gadget2`; the id fits the slot (Registry / Gadgets) |
| Restore | - | - | - | BuildingCut | - | - |
| QuickReset | - | - | - | QuickTests | - | - |
| QuickHeal | - | - | - | QuickTests | - | alive |
| SpawnDummy | - | - | - | QuickTests | - | `QuickTests.MaxDummies` |
| ClearEffects | - | - | - | QuickTests | - | - |
| Recharge | - | - | - | QuickTests | - | - |
| SpawnCreature | str | - | - | Creatures | - | in `Creatures.Ids`, plus the `Creatures.Max` cap |
| ClearCreatures | - | - | - | Creatures | - | - |
| SetSpeed | num | - | - | Movement | - | clamped to `[Speed.Min, Speed.Max]`, rounded to `Speed.Step` |
| SetFreezeSeconds | int | - | - | Targeting | - | in `Freeze.Choices` |

Freeze, Detonate and Track always re-validate on the server: an alive combatant model (player character, CrosswireBot or dummy), range at most `Target.MaxRangeStuds`, LOS (section 3.3 `losClear`), and policy (`canAffect`). The client target lock is only a hint.

Note on Punch. Server reach and cone checks use the server's head CFrame, not `dir` alone. `dir` must be within `HandCombat.AimToleranceDegrees` of the head-to-target direction for the target that is hit.

### 2.5 Attributes (D6, plus the spec additions marked +)

Player attributes. CreatorSystem writes all of them unless an owner is named.

| Attribute | Type | Writer | Meaning |
|---|---|---|---|
| `CreatorAuthorized` + | bool | CreatorSystem | Set only on authorized players, after `Permissions` resolves. The client shows the CREATOR launcher from it. **Not an authority:** the server always calls `Permissions.isAuthorized`. |
| `CreatorMode` | bool | CreatorSystem | authorized AND master switch on |
| `Creator_<ToggleId>` | bool | CreatorSystem | one per id in `ToggleIds` (`Creator_Fly`, ...) |
| `Creator_SpeedMul` | number 1..4 | Movement | super speed multiplier (default `Speed.Default`) |
| `Creator_FreezeSeconds` | 8, 12 or 15 | Targeting | default `Freeze.DefaultSeconds` |
| `Creator_TestSession` | bool | CreatorSystem | Set on EVERY player while `Gate.matchIsTest()`. Cleared at MatchStarting. |
| `Creator_DodgeUntil` + | number (server time) | Movement | end of the dodge i-frames |
| `Creator_RewardsOff` + | bool | CreatorSystem | Public sessions: this player's rewards are off for this server (sticky) |
| `Loadout_CombatUntil` + | number (server time) | LoadoutSystem (equip) | last combat time + `Equip.OutOfCombatSeconds`. Throttled. |
| `Loadout_SwapReadyAt` + | number (server time) | LoadoutSystem (equip) | when the next live swap is allowed |

Character or bot model attributes:

| Attribute | Type | Writer | Meaning |
|---|---|---|---|
| `FrozenUntil` | number (`workspace:GetServerTimeNow()`) | StatusSystem (targeting) | frozen while > now |
| `Betrayed` | bool | Targeting | this bot attacks its own team (D14) |
| `CreatorTracked` | number (server time) | Targeting | tracked until |
| `CreatorSpawned` + | bool | QuickTests, Creatures | Made by creator mode. `Gate.isCreatorKill(model)` is true for it. Cleaned on reset. |
| `CreatorOwner` + | number (UserId) | QuickTests, Creatures | who spawned it |
| `CreatorCutPiece` + | bool | BuildingCut | a piece or debris made by a cut (never cut again; restored) |

Clients read attributes only for display. Every server check uses server-side state or attributes the server wrote.

### 2.6 CreatorFx kinds (server -> clients; CreatorFx draws all of them)

The client ignores unknown kinds. The server sends to everyone (`ctx.fx`) unless "to" is noted. Times are `workspace:GetServerTimeNow()`.

| Kind | Args | Sent by | Visual |
|---|---|---|---|
| `DomainOpen` | `(casterUserId: number, centre: Vector3, radius: number, endsAt: number, team: string)` | Domain | the black-glass obelisk rises and floats; crimson slash rings; dozens of animated crimson arcs inside the radius; cyan dome shimmer around allies of `team` and the caster |
| `DomainClose` | `(casterUserId: number)` | Domain | the obelisk shatters into shards; arcs fade |
| `Shake` (to) | `(intensity: number, seconds: number)` | Domain | camera shake through `CameraController.addCinematicSource("CreatorShake", ...)` |
| `Burst` | `(centre: Vector3, radius: number)` | Domain | stylized energy shell (white core, cyan-magenta rim), shock ring, no smoke or fireball |
| `Slash` | `(origin: Vector3, direction: Vector3, length: number, normal: Vector3?, userId: number?)` | BuildingCut | a crimson blade arc along the line. `length` is the lane clipped at the first structure that cannot be cut; `normal` is the blade-plane normal (merge note: added by domain; a missing normal draws a level blade). `userId` is the slasher: other clients play the `Slash.SwingClip` swing on them; the slasher's own client skips the echo of a swing it already drew (TRUE_SLASH.md 5) |
| `Cut` | `(face: CFrame, faceSize: Vector2, color: Color3)` | BuildingCut | glowing cut face (emissive plane that fades over `Cut.FaceGlowSeconds`) plus sparks (legacy; the true-geometry path sends `CutFace`) |
| `CutFace` | `(outline: {Vector3}, normal: Vector3, color: Color3, material: string, slide: Vector3)` | BuildingCut | the true cut outline (at most `Cut.MaxCapPoints` points) as a face that cools from white-hot through crimson to `color`, neon cracks, sparks, dust and chips; `slide` is the falling piece's direction (zero when nothing falls) |
| `SkinFade` | `(cframe: CFrame, size: Vector3)` | BuildingCut | a building's visual shell fades out when its walls are first cut |
| `TerrainCut` | `(point: Vector3, normal: Vector3, along: Vector3, length: number, halfWidth: number, color: Color3, chunks: number)` | TerrainCut | a glowing slot along the blade sheet in the terrain, dust and grit |
| `Erupt` | `(vent: Vector3, seconds: number, shakeRadius: number, craterRadius: number, onlyUserId: number, onlyTeam: string)` | Volcano | stylized lava fountain, ash plume, embers, glow and ground shake for `seconds`; on Public servers `onlyUserId` / `onlyTeam` name the slasher and their team, and nobody else feels the shake (0 / "": everyone in range) |
| `EruptEnd` | `(vent: Vector3)` | Volcano | the eruption fades |
| `LavaBombs` | `(seed: number, count: number, vent: Vector3, bias: Vector3, flights: {number})` | Volcano | glowing lava bombs on the arcs `LavaBallistics.bombs(seed, ...)` gives, each ending in a splash after its flight time |
| `FreezeShell` | `(model: Model, untilAt: number)` | Targeting | ice-blue crystal shell around the model, plus a BillboardGui countdown |
| `FreezeEnd` | `(model: Model)` | Targeting | the shell shatters |
| `DetonateCharge` | `(model: Model, seconds: number)` | Targeting | red-white charge glyph ring (geometric only: concentric rings and ticks, no letters or symbols) around the model |
| `DetonateBurst` | `(position: Vector3, radius: number)` | Targeting | stylized energy burst |
| `Track` (to creator) | `(model: Model, untilAt: number)` | Targeting | cyan Highlight and a distance tag, only on the creator's client |
| `HandShot` | `(origin: Vector3, direction: Vector3, speed: number, shotId: number)` | HandCombat | cyan tracer that travels at `speed` |
| `HandHit` | `(shotId: number, position: Vector3)` | HandCombat | impact spark; ends the tracer |
| `Punch` | `(position: Vector3, comboIndex: number)` | HandCombat | impact ring (the finisher's is bigger) |
| `Dodge` | `(model: Model, from: Vector3, to: Vector3)` | Movement | afterimage streak |
| `Knock` (to victim) | `(velocity: Vector3)` | ctx.knock | the client adds the velocity to its own root (players push themselves) |
| `Shield` | `(model: Model, on: boolean)` | Targeting | faint cyan shimmer while Shielded |

FlowNotice kinds:
- `"Creator"`: neutral toast.
- `"CreatorError"`: red, because FlowController colours kinds that end in "Error".
- `"CreatorTest"`: neutral. Its text is always `Notices.TestSession`.

---

## 3. Server

### 3.1 Permissions (`src/server/Systems/Permissions.luau`, core, D2/D3)

```lua
export type SessionKind = "Studio" | "Private" | "Public"
Permissions.Resolved: Signal.Signal  -- (player: Player, authorized: boolean), fired once per player after resolve
function Permissions.init()          -- PlayerAdded -> task.spawn(resolve); PlayerRemoving -> drop cache
function Permissions.start()         -- resolves players already present
function Permissions.isAuthorized(player: Player): boolean  -- cached; false until resolved; never yields
function Permissions.whenResolved(player: Player): boolean  -- yields (at most Permissions timeout) until resolved; for CreatorSystem
function Permissions.sessionKind(): SessionKind             -- pure: IsStudio -> "Studio"; game.PrivateServerId ~= "" -> "Private"; else "Public"
```
- The server module holds `local ALLOWLIST: { number } = {}`. A comment above it says: "Add extra creator UserIds here. Never put them in replicated config."
- A player is authorized when any of these is true:
  - `RunService:IsStudio()`.
  - Their UserId is in ALLOWLIST.
  - `game.CreatorType == Enum.CreatorType.User and game.CreatorId ~= 0 and player.UserId == game.CreatorId`.
  - `game.CreatorType == Group`, and `pcall(player.GetRankInGroup, player, game.CreatorId)` returns a rank `>= CreatorConfig.GroupRankMin` (254).
- The result is cached per player on PlayerAdded. A pcall failure counts as not authorized and is logged once.
- `OwnerPerks` keeps its own owner rule. It is not changed here.

### 3.2 Gate (`src/server/Creator/Gate.luau`, core, D4)

Gate is dependency-free: no `require` and no services. State is keyed by UserId, so it survives a rejoin within the server.

```lua
export type SessionKind = "Studio" | "Private" | "Public"
function Gate.setSessionKind(kind: SessionKind)        -- CreatorSystem.init
function Gate.sessionKind(): SessionKind               -- default "Public" until set
function Gate.rewardsBlocked(player: Player): boolean  -- matchTest or blockedUsers[player.UserId]
function Gate.matchIsTest(): boolean
function Gate.isCreatorKill(attacker: any): boolean
	-- Player: true when the UserId is in matchCreators or sessionCreators.
	-- Model:  true when model:GetAttribute("CreatorSpawned") == true. (A Betrayed bot's kills on enemies count.)
function Gate.isBetrayedTeamKill(attacker: any, victimTeam: any): boolean
	-- true when attacker is a Betrayed model whose CrosswireTeam == victimTeam; StatsSystem skips those hits.
	-- Anything else (nil, string, destroyed): false. Must never error.
function Gate.markCreator(player: Player, sticky: boolean) -- sticky = for the whole server session (Public)
function Gate.blockUser(userId: number)                 -- Public: this user's rewards are off for the server session
function Gate.setMatchTest(on: boolean)                 -- CreatorSystem only
function Gate.resetMatch()                              -- clears matchTest and matchCreators; keeps sticky sets
function Gate.snapshot(): { matchTest: boolean, blocked: number, creators: number } -- debug / smoke test
```

How CreatorSystem calls Gate, in `noteUse(player)`:
- **Public session:**
  - On the first use, or on master on: `Gate.blockUser(userId)`, `Gate.markCreator(player, true)`, set `Creator_RewardsOff=true`.
  - Send FlowNotice `"Creator"` `Notices.PublicCreator`, once per server session.
- **Studio or Private session:**
  - Always `Gate.markCreator(player, false)`.
  - If `MatchSystem.isRunning()` and not yet `Gate.matchIsTest()`: call `Gate.setMatchTest(true)`, set `Creator_TestSession=true` on every player, and send FlowNotice `"CreatorTest"` `Notices.TestSession` to every player. New players joining while the match is a test also get the attribute and the notice.
- **On `MatchSystem.MatchStarting`:**
  - `Gate.resetMatch()` and clear `Creator_TestSession` on everyone.
  - For every player with `CreatorMode` on and at least one toggle on: run `noteUse(player)` again. In Studio or Private, the new match is a test again immediately.
- Turning master `CreatorMode` on in Studio or Private does not make a test by itself. The first toggle or non-setting action during a running match does.

### 3.3 CreatorContext (built by CreatorSystem, passed to every handler)

```lua
export type ClearReason = "Disabled" | "DisableAll" | "Respawn" | "Leaving" | "ClearEffects"
export type ResetReason = "MatchEnd" | "Setup" | "Start" | "Restore"
export type Target = {
	model: Model, root: BasePart, humanoid: Humanoid,
	player: Player?,   -- owner when it is a player character
	team: string?,     -- "Teal" | "Amber" | nil
	isBot: boolean,    -- parent == MapSystem.bots
	isDummy: boolean,  -- parent == MapSystem.dummies
	name: string,
}
export type CreatorContext = {
	-- references (no requires needed in handlers for these)
	Config: any,       -- CreatorConfig
	Catalog: any,      -- CreatorCatalog
	Gate: any,         -- Gate
	Weapon: any,       -- WeaponSystem
	Status: any,       -- StatusSystem
	Bots: any,         -- BotSystem
	Map: any,          -- MapSystem
	Teams: any,        -- TeamSystem
	Match: any,        -- MatchSystem
	Environment: any,  -- server/Environment/Environment.luau (applyExplosion, applyDamage, ...)
	Net: any,          -- Shared.Net (handlers never create remotes)

	now: () -> number,                                   -- workspace:GetServerTimeNow()
	sessionKind: () -> SessionKind,
	isOn: (player: Player, toggleId: string) -> boolean, -- CreatorMode and Creator_<id>, from server state
	creatorBody: (player: Player) -> (Model?, BasePart?, Humanoid?, BasePart?), -- alive character, root, humanoid, head
	combatants: () -> { Target },                        -- MapSystem.combatants() + MapSystem.dummies, alive only
	targetOf: (value: any) -> Target?,                   -- resolve a Model (or part) to a Target, alive only
	isEnemy: (creator: Player, model: Model) -> boolean,
	canAffect: (creator: Player, model: Model) -> boolean,
	validateTarget: (creator: Player, value: any, maxRange: number, needLos: boolean) -> (Target?, string?),
	losClear: (from: Vector3, to: Vector3, ignore: { Instance }?) -> boolean,
	damage: (creator: Player, model: Model, amount: number, sourceId: string, from: Vector3?) -> boolean,
	knock: (model: Model, velocity: Vector3) -> (),
	fx: (kind: string, ...any) -> (),                    -- CreatorFx:FireAllClients
	fxTo: (player: Player, kind: string, ...any) -> (),  -- CreatorFx:FireClient
	notice: (player: Player, text: string, kind: string?) -> (), -- FlowNotice, kind default "Creator"
	audit: (player: Player?, what: string, detail: string?) -> (),
	cooldownReady: (player: Player, key: string, seconds: number) -> boolean, -- consumes; NoCooldowns scaled; floor MinIntervalSeconds
	resetCooldowns: (player: Player) -> (),
	runFolder: (name: string) -> Folder,                 -- child of MapSystem.runtime (never shot-queried); created once
	clearEffects: (player: Player) -> (),                -- every handler's clearPlayer(player, "ClearEffects") (QuickTests)
	CharacterSpawned: any,                               -- Signal (player, character, humanoid) for creators only
}
```

Helper semantics. These are the policy, so implement them exactly.
- `isEnemy(creator, model)`:
  - The creator's team is `TeamUtil.teamOf(creator)`.
  - For a player character, the target's team is the player's team. For bots and dummies, it is `model:GetAttribute("CrosswireTeam")`.
  - It is an enemy when both teams are known and differ.
  - A creator with no team (HQ) treats only `MapSystem.dummies` children as enemies.
- `canAffect(creator, model)` returns true only when all of these hold:
  1. `targetOf(model)` is not nil, so the model is alive.
  2. The model is not the creator's own character.
  3. `isEnemy(creator, model)` is true. Teammates are never affected (D3, D12).
  4. If `sessionKind() == "Public"`, the target is not a player character (`Players:GetPlayerFromCharacter(model) == nil`).
- `losClear(from, to, ignore)`:
  - Raycast `from -> to` with `MapSystem.geometryParams()`, which excludes characters, bots, dummies, cosmetics and runtime.
  - Add `ignore` to the filter list.
  - It is clear when nothing is hit, or the hit is within `Target.LosToleranceStuds` of `to`.
- `validateTarget(creator, value, maxRange, needLos)`:
  - `targetOf(value)` returns nil: return `nil, Notices.NoTarget`.
  - The distance from the creator root to the target root is greater than `maxRange`: return `nil, Notices.OutOfRange`.
  - `needLos` and the head-to-target-root line is not clear: return `nil, Notices.NoLineOfSight`.
  - `not canAffect`: return `nil, Notices.Policy`.
  - Otherwise return the target.
- `damage(creator, model, amount, sourceId, from)`:
  - Return false when `not canAffect`.
  - Assert that `sourceId` starts with `"creator_"`.
  - Otherwise call `WeaponSystem.damage(creator, model, amount, sourceId, from)`.
  - The `creator_` prefix makes the Targeting damage modifier return bypass=true (section 3.6.2).
  - Note: `WeaponSystem.damage` still requires the creator to be deployed and armed, and players and bots to be in live combat. Studio dummies are always damageable.
- `knock(model, velocity)`:
  - Player character: `fxTo(owner, "Knock", velocity)`.
  - Otherwise: `root.AssemblyLinearVelocity += velocity`, the same as `MeleeAbilitySystem.knock`.
- `cooldownReady(player, key, seconds)`:
  - When NoCooldowns is on, `seconds * NoCooldownsScale`.
  - The result is never below `MinIntervalSeconds`.
  - Keys are free strings, so handlers can keep sub-cooldowns.

### 3.4 CreatorSystem (`src/server/Systems/CreatorSystem.luau`, core)

Public API:
```lua
function CreatorSystem.init()
function CreatorSystem.start()
function CreatorSystem.isOn(player: Player, toggleId: string): boolean
function CreatorSystem.auditLog(): { AuditEntry }   -- copy, newest last
export type AuditEntry = { t: number, userId: number, name: string, kind: "toggle" | "action" | "denied" | "error" | "info", id: string, ok: boolean, detail: string? }
```

Routing tables (constants in CreatorSystem):
```lua
local HANDLERS = { "Movement", "Targeting", "Domain", "BuildingCut", "HandCombat", "Equip", "Creatures", "QuickTests" }
local TOGGLE_OWNER = { Fly = "Movement", SuperSpeed = "Movement", SuperJump = "Movement", Dodge = "Movement", NoCooldowns = "Movement",
	OneShot = "Targeting", Goggles = "Targeting", Betrayal = "Targeting", Shielded = "Targeting",
	Domain = "Domain", OverloadBurst = "Domain", BuildingSlash = "BuildingCut", HandCombat = "HandCombat" }
local ACTION_OWNER = { Freeze = "Targeting", Detonate = "Targeting", Track = "Targeting", SetFreezeSeconds = "Targeting",
	DomainCast = "Domain", Burst = "Domain", Slash = "BuildingCut", Restore = "BuildingCut",
	Punch = "HandCombat", HandShot = "HandCombat", Dodge = "Movement", SetSpeed = "Movement",
	EquipNow = "Equip", SpawnCreature = "Creatures", ClearCreatures = "Creatures",
	QuickReset = "QuickTests", QuickHeal = "QuickTests", SpawnDummy = "QuickTests", ClearEffects = "QuickTests", Recharge = "QuickTests" }
```

Lifecycle:
- `init()`:
  - `Gate.setSessionKind(Permissions.sessionKind())`.
  - Build `ctx`.
  - For each name in `HANDLERS`, `FindFirstChild` it in `script.Parent.Parent.Creator`. A module that is missing or fails `require` / `init` is logged with `warn` and marked unavailable. Its toggles and actions answer `CreatorError "Not available yet"`. This lets packages land independently.
  - Connect `Net.event("CreatorToggle").OnServerEvent` and `Net.event("CreatorAction").OnServerEvent`.
- `start()`:
  - `Players.PlayerAdded` and existing players: `task.spawn` with `Permissions.whenResolved(player)`. If authorized, set `CreatorAuthorized=true`, every `Creator_<id>=false`, `CreatorMode=false`, and `Creator_TestSession=Gate.matchIsTest()` on every player.
  - `player.CharacterRemoving`: call `clearPlayer(player, "Respawn")` on every handler. Toggles stay on.
  - `TeamSystem.CharacterSpawned`: fire `ctx.CharacterSpawned` for players with `CreatorMode`. Handlers re-apply their effects, for example jump power.
  - `Players.PlayerRemoving`: call `clearPlayer(player, "Leaving")` on every handler and drop per-player state. Gate keeps its UserId state.
  - `MatchSystem.MatchStarting:Connect(onMatchStarting)` (section 3.2).
  - `MatchSystem.WorldReset:Connect(function(reason) for each handler: resetWorld(reason) end)`.
  - Call `Handler.start?(ctx)` in order.
- Audit: append every accepted, refused and erroring call to a ring of `Audit.MaxEntries`. Print `"[Creator] <name> <kind> <id> ok|<err>"` when `Audit.Print`.
- Every handler call goes through `pcall`. An erroring handler never breaks the remote loop.

### 3.5 Handler module API (every file in `src/server/Creator/` except Gate)

```lua
export type Handler = {
	init: (ctx: CreatorContext) -> (),
	start: ((ctx: CreatorContext) -> ())?,
	onToggle: (player: Player, toggleId: string, on: boolean) -> (),            -- attribute already set
	onAction: (player: Player, actionId: string, a: any, b: any, c: any) -> (boolean, string?),
	clearPlayer: (player: Player, reason: ClearReason) -> (),                   -- undo effects THIS player caused
	resetWorld: (reason: ResetReason) -> (),                                   -- match/world reset
}
```
- A handler with no toggles has an `onToggle` that does nothing. A handler with no actions returns `false, nil` from `onAction`.
- `clearPlayer` has these reasons:
  - `"Disabled"`: one toggle went off. CreatorSystem calls `onToggle(..., false)` and never calls clearPlayer with "Disabled". The reason is reserved.
  - `"DisableAll"`: all off. Remove everything this creator made, including creatures, active domains and projectiles. Buildings stay cut until Restore or reset.
  - `"Respawn"`: the character went away. Stop per-character things: domain, projectiles, fly helpers. Toggles stay.
  - `"Leaving"`: like DisableAll.
  - `"ClearEffects"`: remove effects caused by this creator (frozen targets, tracks, active domain, projectiles, the creator's own statuses). Keep toggles, buildings and creatures.
- `resetWorld` gets the `MatchSystem.WorldReset` reason. BuildingCut restores every original and Creatures removes all creatures, for every reason.

#### 3.6.1 Movement (`src/server/Creator/Movement.luau`, movement)

- **init:**
  - `MeleeAbilitySystem.setCooldownScaleHook(function(p) return if ctx.isOn(p, "NoCooldowns") then 0 else 1 end)`.
  - `ctx.CharacterSpawned:Connect(apply jump)`.
- **onToggle:**
  - `SuperJump`: `humanoid.UseJumpPower = true` and `JumpPower = Config.Match.JumpPower * Jump.Multiplier`. Off restores `Config.Match.JumpPower`.
  - `SuperSpeed`: when on and `Creator_SpeedMul` is nil, set it to `Speed.Default`.
  - `Fly` and `Dodge`: nothing on the server. They are attribute gates.
- **onAction:**
  - `SetSpeed(mul)`: clamp and round, then `player:SetAttribute("Creator_SpeedMul", v)`.
  - `Dodge(dir)`:
    - The cooldown is the generic action cooldown `Cooldowns.Dodge`, applied by CreatorSystem before the handler runs.
    - Requires alive and not frozen.
    - Sets `Creator_DodgeUntil = now + Dodge.IFrameSeconds`.
    - Calls `MeleeAbilitySystem.grantPhase(character, Dodge.IFrameSeconds)`.
    - Sends `ctx.fx("Dodge", character, root.Position, root.Position + dir * Dodge.DistanceStuds)`.
    - The client moves itself.
- **clearPlayer:** restore jump power and clear `Creator_DodgeUntil`.
- CoreSystem exemption: section 5.6.

#### 3.6.2 Targeting (`src/server/Creator/Targeting.luau`, targeting)

- **init:**
  - `WeaponSystem.setDamageModifier(modifier)`.
  - `BotSystem.setBetrayalFilter(filter)`.
  - `MapSystem.bots.ChildAdded`: re-apply `Betrayed` when any creator has Betrayal on.
- **modifier(attacker, victim, damage, weaponId) -> (number, boolean).** The first rule that matches wins:
  1. `Players:GetPlayerFromCharacter(victim)` is a player with `ctx.isOn(owner, "Shielded")`: return `0, false`.
  2. That victim player's `Creator_DodgeUntil` is greater than `ctx.now()`: return `0, false`.
  3. `attacker` is a Player with `CreatorMode`, `weaponId` starts with `"creator_"`, and `ctx.canAffect(attacker, victim)`: return `damage, true` (bypass down and armor, D12).
  4. `attacker` has `OneShot` on and `ctx.canAffect(attacker, victim)`: return `math.max(damage, OneShot.Damage), true`.
  5. Otherwise: return `damage, false`.
- **filter(bot, candidate) -> boolean:**
  - Candidate is a bot or dummy: true.
  - Candidate is a player character: true only when `ctx.sessionKind() ~= "Public"` and `Betrayal.AllowHumansInTestSessions`.
- **onToggle Betrayal:**
  - On: every child of `MapSystem.bots` whose `CrosswireTeam ~= TeamUtil.teamOf(player)` gets `Betrayed=true`.
  - Off: clear `Betrayed`, but only when no other creator still has Betrayal on.
  - Never change `bot.team` or `CrosswireTeam`.
- **onToggle Shielded:** `ctx.fx("Shield", character, on)`.
- **Freeze:**
  - Run validateTarget.
  - `seconds = b if b is in Choices, else Creator_FreezeSeconds`.
  - `ctx.Status.apply(t.model, "Frozen", seconds)`.
  - `ctx.fx("FreezeShell", t.model, ctx.now() + seconds)`.
  - Remember `(model -> creator)` so clearPlayer can unfreeze. When it clears, send `ctx.fx("FreezeEnd", model)`.
- **Detonate:**
  1. Run validateTarget.
  2. `ctx.fx("DetonateCharge", model, Detonate.ChargeSeconds)`.
  3. `task.delay(ChargeSeconds)`. After the delay:
     - If the target is still alive and `canAffect`: `ctx.damage(p, model, Detonate.TargetDamage, "creator_detonate", pos)`.
     - Splash: every other `ctx.combatants()` entry within `SplashRadius` that passes canAffect gets `ctx.damage(..., SplashDamage, "creator_detonate_splash", pos)`.
     - `ctx.Environment.applyExplosion(pos, Detonate.PropRadius, Detonate.PropDamage, p)`. This wakes props and damages pre-fractured walls.
     - `ctx.fx("DetonateBurst", pos, SplashRadius)`.
  4. If the target died or left during the charge, the burst still plays at the last position and nothing is damaged.
- **Track:**
  - Run validateTarget.
  - `model:SetAttribute("CreatorTracked", now + Track.Seconds)`.
  - `ctx.fxTo(p, "Track", model, until)`.
- **SetFreezeSeconds:** `player:SetAttribute("Creator_FreezeSeconds", n)`.
- **clearPlayer:** unfreeze what this creator froze (`Status.clear(model, "Frozen")`), clear the tracks they made, and clear Betrayed if their toggle went off.
- **resetWorld:** clear `CreatorTracked` everywhere. StatusSystem already clears Frozen when the phase leaves live combat.

#### 3.6.3 Domain (`src/server/Creator/Domain.luau`, domain; D8 and Burst)

- **DomainCast:**
  - One active domain per caster.
  - `centre` is the caster root position at cast time. The domain is fixed in place.
  - `endsAt = now + Domain.DurationSeconds`.
  - `ctx.fx("DomainOpen", userId, centre, Domain.Radius, endsAt, team)`.
  - Tick every `Domain.TickSeconds` until `endsAt`, the caster dies, or clearPlayer. Each tick:
    - For every `ctx.combatants()` entry within `Domain.Radius` of centre (3D distance) that passes canAffect: `ctx.damage(caster, model, Domain.DamagePerTick, "creator_domain", centre)`.
    - Every `Domain.CutEveryTicks` ticks: `BuildingCut.cutInSphere(caster, centre, Domain.Radius, Domain.CutsPerPulse)`, up to `Domain.CutsPerCast` in total.
    - Players inside the radius get `ctx.fxTo(p, "Shake", Domain.ShakeIntensity, Domain.TickSeconds * 1.5)`. This includes enemies, allies and the caster.
  - Kills are credited through `WeaponSystem.damage` (`ctx.damage`).
  - Teammates and the caster are never damaged. The cyan dome is drawn by CreatorFx.
  - On end: `ctx.fx("DomainClose", userId)`.
- **Burst:**
  - Centre is the caster root.
  - Every enemy within `Burst.Radius` that passes canAffect: `ctx.damage(..., Burst.Damage, "creator_burst", centre)`, then `ctx.knock(model, away * Burst.Knockback + up * Burst.KnockUp)`.
  - `ctx.Environment.applyExplosion(centre, Burst.Radius, Burst.PropDamage, caster)`.
  - `ctx.fx("Burst", centre, Burst.Radius)`.
  - Burst cuts nothing.
- Domain may `require(script.Parent.BuildingCut)`.

#### 3.6.4 BuildingCut (`src/server/Creator/BuildingCut.luau`, domain; D9)

Module API. Domain uses it besides the handler API.
```lua
function BuildingCut.eligible(part: Instance): boolean
function BuildingCut.cutPart(part: BasePart, planePoint: Vector3, planeNormal: Vector3, by: Player?): boolean
function BuildingCut.cutAlong(by: Player, origin: Vector3, direction: Vector3, length: number, maxCuts: number): number
function BuildingCut.cutInSphere(by: Player, centre: Vector3, radius: number, maxCuts: number): number
function BuildingCut.restoreAll(): number   -- returns originals restored
```

- **Eligibility.** A part is eligible only when ALL of these hold:
  - `part.ClassName == "Part"` and `part.Shape == Enum.PartType.Block`. No MeshPart, Union, Wedge or Truss.
  - It is a descendant of `ArenaSystem.active().model`, or of `workspace.FloodlineStation` when that is the active arena.
  - It is not under `MapSystem.runtime`, `MapSystem.refs.cosmetic`, `MapSystem.bots`, `MapSystem.dummies` or any character.
  - `part.Anchored`, `part.CanCollide`, and `part.Transparency < 0.95`.
  - It has no CollectionService tag, and no ancestor Model has a tag. That covers EnvProtected, EnvDestructible, EnvProp, EnvDoor and the rest.
  - It has none of the attributes in `Cut.ExcludeAttributes`, and no ancestor has them.
  - Neither its name nor any ancestor name contains (case-insensitive) a word from `Cut.ExcludeNamePatterns`.
  - It does not intersect any `EnvProtected`-tagged volume.
  - It has no `JointInstance` or `WeldConstraint` children, and no `CreatorCutPiece` attribute.
  - Every axis is in `[Cut.MinPartAxis, Cut.MaxPartAxis]` and volume is at most `Cut.MaxPartVolume`.
- **Cut** (`cutPart`):
  1. `PlaneSplit.split(part.CFrame, part.Size, planePoint, planeNormal, Cut.MinPieceThickness)`. If it returns nil, the cut is skipped.
  2. Snapshot the original once: `part:Clone()` into `ServerStorage.<Cut.SnapshotFolder>`, with a record `{ clone, parent }`.
  3. Destroy the original.
  4. Make two `Part`s from the boxes. Copy Color, Material, MaterialVariant, Reflectance, Transparency, CastShadow and CollisionGroup. Set attribute `CreatorCutPiece=true` and parent them to the original parent.
  5. The upper piece (`PlaneSplit.upperIndex`) is unanchored and network-owned by the server (`SetNetworkOwner(nil)`).
  6. If `PlaneSplit.tilt(planeNormal, snappedAxis) > rad(Cut.SlideTiltDegrees)`, apply `AssemblyLinearVelocity += PlaneSplit.slideDirection(...) * Cut.SlideImpulse`. A side cut slides off; a straight cut drops.
  7. `ctx.fx("Cut", faceCFrame, faceSize, part.Color)`.
  8. Run the support check from both pieces' neighbours.
- **Support.** For each anchored eligible neighbour of a removed or unanchored piece (`workspace:GetPartBoundsInBox` with padding `Cut.SupportPadding`, limited to eligible parts):
  - Run a BFS over anchored eligible parts that touch, visiting at most `Cut.SupportSearchParts` parts.
  - The set is **supported** when the BFS reaches either:
    - an anchored part that is not eligible (map structure, floors, large parts), or
    - an anchored part whose bottom is within `Cut.SupportPadding` of the arena floor height.
  - If the search hits the cap without an answer, the set counts as supported (conservative).
  - An unsupported set is snapshotted, unanchored and server-owned.
- **Caps:**
  - Once unanchored, a piece or debris part is moved to `ctx.runFolder(Cut.DebrisFolder)`. It is then out of the map geometry, never shot-queried and never part of a support search.
  - At most `Cut.MaxDebris` loose parts. When over, destroy the oldest.
  - Loose parts are destroyed after `Cut.DebrisLifetimeSeconds`.
  - At most `Cut.MaxCutsPerSecond` cuts server-wide, and `Cut.MaxSnapshots` originals.
- **Restore** (action, and `resetWorld` for every reason):
  - Destroy every `CreatorCutPiece` and loose debris.
  - Re-parent every snapshot clone to its recorded parent.
  - Clear the records. Restore is idempotent.
- **Slash(origin, dir):**
  - Requires BuildingSlash.
  - The origin is replaced by the server head position, after the tolerance check.
  - Raycast and sweep along `dir` for `Slash.RangeStuds`, width `Slash.WidthStuds`. Damage canAffect enemies in the lane with `ctx.damage(..., Slash.Damage, "creator_slash")`.
  - `cutAlong(..., Slash.MaxCuts)`. **As merged** (domain deviation): the blade plane contains `dir` and the horizontal `right = dir:Cross(Vector3.yAxis)`; its normal is `right:Cross(dir)`, unitized. A level look gives a straight cut (the top drops); a pitched look tilts it past `Cut.SlideTiltDegrees` (the top slides off). A vertical plane would always snap to a horizontal axis on an upright wall, so nothing would ever be "above the cut".
  - **Upper piece (as merged):** unanchored only when the snapped axis is mostly vertical (`|worldNormal.Y| >= cos 45°`). Cuts across a horizontal axis leave both pieces anchored and the support check decides.
  - `ctx.fx("Slash", origin, dir, laneLength, normal)` (lane clipped at the first structure that cannot be cut).

#### 3.6.5 HandCombat (`src/server/Creator/HandCombat.luau`, hands; D16)

- **Punch(dir, comboIndex):**
  - The server keeps per-creator `{ nextIndex, lastAt }`.
    - `comboIndex == nextIndex` is accepted only when `now - lastAt <= HandCombat.ComboWindowSeconds` and `now - lastAt >= Combo[prev].seconds * HandCombat.MinStepFraction`.
    - Any other index resets the combo, and only `comboIndex == 1` is accepted.
  - Target selection, by the server:
    - Choose the nearest `ctx.combatants()` entry within reach `HandCombat.ReachStuds + HandCombat.ReachSlackStuds` from the head.
    - It must be inside a cone of `HandCombat.ConeDegrees` around the head look vector (`head.CFrame.LookVector`), and the angle between `dir` and the head-to-target direction must be at most `HandCombat.AimToleranceDegrees`.
    - It must pass `losClear` and canAffect.
  - Damage `Combo[i].damage` with `"creator_punch"`. Index 4 also knocks with `FinisherKnockback` and `FinisherKnockUp`.
  - `ctx.fx("Punch", hitPos, i)`.
  - A miss is still `ok`, so the combo advances.
- **HandShot(origin, dir):**
  - Rate is `HandCombat.Shot.PerSecond`. The cooldown key `HandShot` is never scaled below `1 / PerSecond`.
  - Origin tolerance is checked, then the origin is replaced by the server head position.
  - Caps: `Shot.MaxLivePerPlayer` and `Shot.MaxLiveTotal`. Over the cap the shot is refused silently.
  - The server steps the projectile on `RunService.Heartbeat`: `pos += dir * Shot.SpeedStudsPerSecond * dt`. Each step raycasts the segment against `MapSystem.geometryParams()` plus combatant models.
  - On the first character hit that passes canAffect: `ctx.damage(..., Shot.Damage, "creator_handshot", origin)`, then `ctx.fx("HandHit", id, pos)`. A wall hit ends the shot (no environment damage). Past `Shot.MaxRangeStuds` the shot is removed.
  - Broadcast: `ctx.fx("HandShot", origin, dir, speed, id)`. Ids increase per server.
- **clearPlayer:** drop that player's projectiles and reset the combo.

#### 3.6.6 Equip (`src/server/Creator/Equip.luau`, equip; D17 creators)

- **EquipNow(slot, itemId):**
  - `slot` is one of `Primary, Secondary, Melee, Gadget1, Gadget2`.
  - For hand slots, `Registry.get(itemId)` must exist and its `.slot == slot`. For gadget slots, `Gadgets.get(itemId)` must exist.
  - Call `LoadoutSystem.selectNow(player, slot, itemId)` and return what it returns.

#### 3.6.7 Creatures (`src/server/Creator/Creatures.luau`, equip; D22)

PortWildlifeSystem has no spawn API: it only exports `init` and `start`. So use the showcase path:
- **SpawnCreature(id):**
  - `id` is in `Creatures.Ids` (lowercase). `Creatures.Names[id]` gives the PortFauna name.
  - At most `Creatures.Max` creatures exist server-wide. At the cap, return `false, "Creature limit reached"`.
  - Build the model with `PortFauna.create(name, ServerStorage:FindFirstChild("PortFauna"))`. Then call `EyeRestore.apply(model, nil, name)`; it is idempotent, and the template path already calls it through the integrator.
  - Every part: `Anchored=true`, `CanCollide=false`, `CanQuery=false`, `CanTouch=false`.
  - Attributes `CreatorSpawned=true` and `CreatorOwner=userId`. Parent to `ctx.runFolder("CreatorCreatures")`.
  - Place it `Creatures.SpawnDistanceStuds` in front of the creator, snapped to the floor by a raycast.
  - Animate on the server. One Heartbeat loop for all creatures, throttled to `Creatures.StepHz`. Each creature walks a circle of `Creatures.WanderRadiusStuds` at `Creatures.WalkSpeed` using `PortMotion.animate(model, cf, angle)`. Wings and legs come from the angle.
- **ClearCreatures:** destroy all of the creator's creatures. clearPlayer with `DisableAll`/`Leaving` and `resetWorld` (every reason) destroy them too.
- Creatures are visual test props. They never attack and they never take damage.

#### 3.6.8 QuickTests (`src/server/Creator/QuickTests.luau`, core)

- **QuickReset:** `TeamSystem.respawn(player)`.
- **QuickHeal:** `humanoid.Health = humanoid.MaxHealth` and `StatusSystem.clear(character)`. The `Armor` attribute is left alone.
- **SpawnDummy:**
  - Call `DevCommands.makeDummy(enemyTeam, "CreatorDummy", position)`. That is the exported helper (section 5.10). Position is `QuickTests.DummyDistanceStuds` in front of the creator root.
  - Set `CreatorSpawned=true` and `CreatorOwner`.
  - Cap: `QuickTests.MaxDummies` dummies with `CreatorSpawned` in `MapSystem.dummies`.
  - `enemyTeam` is `TeamUtil.other(team)`, or `"Amber"` without a team.
- **ClearEffects:** calls `ctx.clearEffects(player)`. CreatorSystem implements that callback as `clearPlayer(player, "ClearEffects")` on every handler. This keeps QuickTests free of any CreatorSystem require.
- **Recharge:**
  - `MeleeAbilitySystem.clearCooldowns(player)`.
  - Clear the gadget ready attributes for this player: `player:SetAttribute(Gadgets.readyAttribute(id), nil)` for every id in `Gadgets.all()`. This is the same as DevCommands `recharge`.
  - `ctx.resetCooldowns(player)`.
- **resetWorld:** destroy `CreatorSpawned` dummies.

`ctx.clearEffects: (player: Player) -> ()` is part of the CreatorContext, in addition to the fields in 3.3.

---

## 4. Client and shared APIs

### 4.1 CreatorClient (`src/client/UI/CreatorClient.luau`, core)

This is the one client entry point for creator state. It holds module-level state and has no UI.

```lua
export type ToggleId = "Fly" | "SuperSpeed" | "SuperJump" | "Dodge" | "OneShot" | "Goggles" | "Betrayal" | "Domain"
	| "BuildingSlash" | "HandCombat" | "OverloadBurst" | "NoCooldowns" | "Shielded"
export type ActionId = string -- one of CreatorConfig.ActionIds
export type AbilityId = "Ascend" | "Descend" | "Dodge" | "Punch" | "HandShot" | "Domain" | "Slash" | "Goggles"
	| "Burst" | "Freeze" | "Detonate" | "Track" | "ZoomIn" | "ZoomOut"
export type TargetInfo = { model: Model, name: string, team: string?, health: number, maxHealth: number,
	distance: number, status: { string } } -- status: "FROZEN 7s", "TRACKED", "BETRAYED", "DOWNED", "BOT", "DUMMY"
export type AbilityHandler = (pressed: boolean, input: InputObject?) -> ()

function CreatorClient.ensure()                       -- idempotent; attribute listeners on LocalPlayer
function CreatorClient.isAuthorized(): boolean        -- LocalPlayer CreatorAuthorized
function CreatorClient.isEnabled(): boolean           -- LocalPlayer CreatorMode
function CreatorClient.setEnabled(on: boolean)        -- CreatorToggle("CreatorMode", on)
function CreatorClient.isOn(id: ToggleId): boolean    -- CreatorMode and Creator_<id>
function CreatorClient.toggle(id: ToggleId, on: boolean)
function CreatorClient.setAll(on: boolean)            -- CreatorToggle("All", on)
function CreatorClient.action(id: ActionId, a: any?, b: any?, c: any?)  -- fires CreatorAction; records local cooldown hint
function CreatorClient.cooldownLeft(id: ActionId): number -- seconds left from the local hint (HUD rings); 0 when ready
function CreatorClient.speedMul(): number             -- Creator_SpeedMul or Speed.Default
function CreatorClient.setSpeed(mul: number)          -- action("SetSpeed", mul), throttled to Speed slider changes
function CreatorClient.freezeSeconds(): number        -- Creator_FreezeSeconds or Freeze.DefaultSeconds
function CreatorClient.setFreezeSeconds(n: number)    -- action("SetFreezeSeconds", n)
function CreatorClient.testSession(): boolean         -- Creator_TestSession
function CreatorClient.target(): Model?
function CreatorClient.setTarget(model: Model?)       -- fires TargetChanged when it changes; clears itself when the model dies or leaves
function CreatorClient.targetInfo(model: Model?): TargetInfo?
function CreatorClient.registerAbility(id: AbilityId, handler: AbilityHandler): () -> ()  -- returns an unregister function; one handler per id (last wins)
function CreatorClient.press(id: AbilityId, pressed: boolean, input: InputObject?)       -- HUD buttons and keys both call this
function CreatorClient.abilityVisible(id: AbilityId): boolean -- see the table below
function CreatorClient.requestConsole(open: boolean?)  -- fires ConsoleRequested (nil = toggle)
function CreatorClient.requestCreatorShop()            -- fires CreatorShopRequested

CreatorClient.Changed: Signal       -- (key: string, value: any); keys: "CreatorMode", "Authorized", "TestSession", "SpeedMul", "FreezeSeconds", and every ToggleId
CreatorClient.TargetChanged: Signal -- (model: Model?)
CreatorClient.AbilitiesChanged: Signal -- () when visibility may have changed (toggles, fly state)
CreatorClient.ConsoleRequested: Signal -- (open: boolean?)
CreatorClient.CreatorShopRequested: Signal -- ()
function CreatorClient.setFlying(on: boolean)  -- CreatorController reports fly state (Ascend/Descend visibility)
function CreatorClient.isFlying(): boolean
```

`abilityVisible`. Every row also requires `isEnabled()`.

| Ability | Visible when |
|---|---|
| Ascend, Descend | `isOn("Fly") and isFlying()` |
| Dodge | `isOn("Dodge")` |
| Punch, HandShot | `isOn("HandCombat")` |
| Domain | `isOn("Domain")` |
| Slash | `isOn("BuildingSlash")` |
| Burst | `isOn("OverloadBurst")` |
| Goggles | `isOn("Goggles")` |
| Freeze, Detonate, Track, ZoomIn, ZoomOut | `isOn("Goggles")` and the goggles view is open (GogglesController calls `CreatorClient.setGogglesOpen(on)`) |

Also: `function CreatorClient.setGogglesOpen(on: boolean)` and `function CreatorClient.gogglesOpen(): boolean`.

Ability owners. Each registers its handler in its controller's `start()`:

| Ability | Owner |
|---|---|
| Ascend, Descend, Dodge | CreatorController |
| Punch, HandShot | HandCombatController |
| Goggles, Freeze, Detonate, Track, ZoomIn, ZoomOut | GogglesController |
| Domain, Slash, Burst | CreatorController. These are one-shot `CreatorClient.action(...)`: Slash sends the camera position and LookVector; the others send no arguments. |

### 4.2 CreatorController (`src/client/Controllers/CreatorController.luau`, movement)

```lua
function CreatorController.init()   -- CreatorClient.ensure()
function CreatorController.start()
function CreatorController.isFlying(): boolean
```
- Watch `CreatorClient.Changed`.
  - While `isAuthorized()`, call `CreatorScreen.mountLauncher()`.
  - While `isEnabled()`, call `CreatorHud.mount()`. When it turns off, call `CreatorHud.unmount()`.
- Console key: `CreatorConfig.Keys.Console` (Backquote). Bind it through ContextActionService at `High + Fly.ActionPriorityOffset`, only while authorized. It calls `CreatorScreen.toggle()`. Also listen to `CreatorClient.ConsoleRequested`.
- **Fly** (D15):
  - Turns on when `isOn("Fly")` and the character is alive.
  - Creates an `Attachment` "CreatorFlyAttachment" on the HRP, a `LinearVelocity` (`VelocityConstraintMode=Vector`, `MaxForce=Fly.MaxForce`) and an `AlignOrientation` (`Mode=OneAttachment`, `Responsiveness=Fly.AlignResponsiveness`).
  - Do not use the Physics humanoid state or PlatformStand. Leave the humanoid's default states alone (it stays in Running/Freefall) and set `humanoid.AutoRotate=false` while flying. Restore AutoRotate when flight stops.
  - Movement: horizontal = `humanoid.MoveDirection` projected on the camera's horizontal basis, times `Fly.HorizontalSpeed * speedMul`. Vertical = `(ascend - descend) * Fly.VerticalSpeed`. Blend toward the target with `1 - exp(-dt * Fly.Responsiveness)`.
  - Orientation follows the camera yaw.
  - Ascend: `Keys.Ascend` (Space, ButtonA). Descend: `Keys.Descend` (LeftControl, C, ButtonL2). Both go through ContextActionService at `High + Fly.ActionPriorityOffset` and return `Sink` only while flying. Touch uses the HUD ASCEND/DESCEND buttons through `CreatorClient.press`.
  - Call `CreatorClient.setFlying(true/false)`.
  - Stops when frozen (`FrozenUntil > now`), on death, or when the toggle goes off. Every instance is destroyed on stop and on CharacterRemoving.
- **Dodge** (`Dodge` ability):
  - Dash direction is `MoveDirection`. When it is zero, use the camera LookVector flattened.
  - Client feel: set `HRP.AssemblyLinearVelocity` toward the dash for `Dodge.DashSeconds` so the move covers `Dodge.DistanceStuds`. Add a small FOV kick through `CameraController.addCinematicSource("CreatorDodge", ...)`.
  - `CreatorClient.action("Dodge", dir)`. Respect `cooldownLeft("Dodge")`.
  - May reuse ideas from `shadow_dash` (MeleeAbilityController). It must not call MeleeAbility remotes.
- **Domain, Slash, Burst** abilities: one-shot actions (section 4.1). PC keys come from `CreatorConfig.Keys`.
- Clean everything up on CharacterRemoving and when CreatorMode goes off. That covers CAS unbinds, constraints and the HUD.

### 4.3 CreatorHud (`src/client/UI/CreatorHud.luau`, console; D20)

```lua
function CreatorHud.mount()         -- creates ScreenGui "CreatorHud" (ResetOnSpawn=false, ScreenInsets=CoreUISafeInsets, DisplayOrder=Ui.HudDisplayOrder)
function CreatorHud.unmount()       -- destroys it and disconnects everything
function CreatorHud.isMounted(): boolean
function CreatorHud.refresh()       -- rebuild visible buttons from CreatorClient.abilityVisible
```
- Buttons appear in this order when visible: ASCEND, DESCEND, DODGE, PUNCH, HAND SHOT, DOMAIN, SLASH, GOGGLES, BURST. Goggles target buttons (FREEZE, DETONATE, TRACK, -, +) belong to GogglesController's overlay, not the HUD.
- Each button is `Ui.HudButton` (56) px, never below `Ui.HudButtonMin` (44) after `Kit.getScale()`.
  - Press and release call `CreatorClient.press(id, true/false)`.
  - A cooldown ring comes from `CreatorClient.cooldownLeft(actionId)`.
  - Ascend and Descend are hold buttons; the others are taps.
- **Touch layout** (`Kit.isTouch()`):
  - A vertical grid of `Ui.HudColumns` columns anchored bottom-right, `Ui.HudRightMargin` from the safe right edge.
  - Its bottom edge sits `Ui.HudClusterClearance` px (times the ControlsController scale) above the bottom of the safe area. That clears the 260x290 ControlsController cluster (`CLUSTER`, anchored bottom-right, `CLUSTER_RIGHT=2`, `CLUSTER_BOTTOM=4`).
  - The top is clamped below `HudController.topReserve() + Ui.HudTopClearance`. If the grid would overflow, it wraps into a third column to the left. It never covers the joystick, which is bottom-left (`JOY_HIT 126`), or the top bar.
- **PC layout:** a slim row bottom-right above the ammo panel. Each button shows its key hint from `CreatorConfig.Keys`.
- Gamepad: buttons are `Selectable=true`. No special bindings beyond `CreatorConfig.Keys` pad entries.
- It is visible only while `CreatorClient.isEnabled()` and `FlowController.view()` is `"Match"` or `"HQ"`. Hidden in Results, Voting and Briefing.
- Corner glyph: the HUD shows a small `TEST SESSION` chip (magenta) while `CreatorClient.testSession()`.
- **As merged (console):** buttons are placed by a measured keep-out solver, not the literal `Ui.HudClusterClearance` formula. On phones the fire cluster fills the right edge from `topReserve` down, so the formula leaves no room. The solver reads the live rects of CrosswireHUD, BlacklineControls (including its Cluster), BlacklineSwim, BlacklineHQ Right/Left, the TouchGui JumpButton and CreatorLauncher (`CreatorHud.occupied(frame, opts)`). It fills columns from the right edge, bottom-up, at 56 px with a 44 px fallback, and never goes above `HudController.topReserve() + Ui.HudTopClearance`. Buttons are TextButtons named `Ability_<Id>`; GogglesController lines its row up against them.

### 4.4 CreatorScreen (`src/client/Screens/CreatorScreen.luau`, console; D19)

```lua
export type Tab = "POWERS" | "COMBAT" | "TARGET" | "WORLD" | "TESTS"
function CreatorScreen.open(tab: Tab?)
function CreatorScreen.close()
function CreatorScreen.toggle()
function CreatorScreen.isOpen(): boolean
function CreatorScreen.mountLauncher()   -- ScreenGui "CreatorLauncher": small CREATOR button top-right under the Roblox top bar (Ui.LauncherSize, IgnoreGuiInset=false)
function CreatorScreen.unmountLauncher()
```
- Modal: `Kit.modal("CreatorConsole", { title = "CREATOR MODE // BLACKLINE", size = Ui.ConsoleSize or Ui.ConsoleSizeCompact (Kit.isTouch()), exclusive = false, displayOrder = Ui.ConsoleDisplayOrder })`.
- Restyle the panel inside the modal only: dark glass (`Ui.Glass`, `Ui.GlassTransparency`) and a `UIStroke` with a cyan-to-magenta `UIGradient`. No Kit edits.
- Header row:
  - Master switch CREATOR MODE ON/OFF (`CreatorClient.setEnabled`).
  - ENABLE ALL and DISABLE ALL (`CreatorClient.setAll`).
  - A `TEST SESSION - NO REWARDS` chip when the session is a test, or `REWARDS OFF` when `Creator_RewardsOff`.
- Tabs and contents. Rows are built from `CreatorCatalog` (order, name, description) and follow the SettingsScreen toggle row pattern (label left, switch right, 44 px min):

| Tab | Contents |
|---|---|
| POWERS | switches: Fly, SuperSpeed (with the SPEED slider 1.0-4.0, step `Speed.Step`, label "x2.0"), SuperJump, Dodge, NoCooldowns, Shielded |
| COMBAT | switches: OneShot, HandCombat, OverloadBurst, Domain, BuildingSlash, Betrayal; buttons CAST DOMAIN, BURST |
| TARGET | Goggles switch; freeze chips 8 / 12 / 15 (`setFreezeSeconds`); target panel from `CreatorClient.targetInfo(CreatorClient.target())` (name, team, HP bar, distance, status lines), refreshed on TargetChanged and every 0.25 s while open; buttons FREEZE / DETONATE / TRACK, disabled without a target |
| WORLD | RESTORE BUILDINGS; SPAWN CREATURE x4 (Aerie, Buoy, Brineback, Cairn); CLEAR CREATURES |
| TESTS | RESET, HEAL, SPAWN DUMMY, CLEAR EFFECTS, RECHARGE |

- Every control calls CreatorClient only. There are no direct remotes.
- A switch shows the attribute state. It does not flip locally until `CreatorClient.Changed` arrives; a pending tint is fine.
- Compact layout on touch: tab rail on the left, two-column grid, 44 px minimum.
- Gamepad: `GuiService.SelectedObject` goes to the first control on open.
- Opened by the launcher button, by Backquote (CreatorController), or by `CreatorClient.ConsoleRequested`. The launcher button and the console are never created for a player who is not authorized.
- **As merged (console):** CreatorController is the only listener of `CreatorClient.ConsoleRequested`; CreatorScreen does not connect it (one answer per request), and `toggle()` also debounces 0.15 s. The `CreatorLauncher` ScreenGui uses DisplayOrder `Ui.HudDisplayOrder + 2` (9): above BlacklineHQ (8) so it takes taps in the HQ view, below Kit modals (30) and the console (`Ui.ConsoleDisplayOrder`, 40). The launcher is placed top-right under the top bar by the same keep-out scan as the HUD.

### 4.5 GogglesController (`src/client/Controllers/GogglesController.luau`, targeting; D10)

```lua
function GogglesController.init()   -- CreatorClient.ensure()
function GogglesController.start()
function GogglesController.isOpen(): boolean
function GogglesController.setOpen(on: boolean)
```
- The `Goggles` ability toggles the view while `isOn("Goggles")`.
- Zoom presets `Goggles.Zooms` = {2, 4, 8}. FOV = `max(Goggles.MinFov, baseFov / zoom)`, applied with `CameraController.setZoomOverride(fov, Goggles.Sensitivity[i])`. `-` and `+` come from the `ZoomOut` / `ZoomIn` abilities and keys. Closing calls `setZoomOverride(nil, nil)`.
- Overlay ScreenGui "CreatorGoggles" (DisplayOrder `Ui.HudDisplayOrder - 1`):
  - cyan/magenta corner brackets and reticle;
  - moving scan lines (`Goggles.ScanLineCount`, `Goggles.ScanSpeed`); count is halved on touch;
  - for the locked target: name, team, HP, distance (metres via `Config.Scale.StudsPerMeter`) and status, from `CreatorClient.targetInfo`;
  - touch buttons FREEZE (shows the current 8/12/15), DETONATE, TRACK, - and +, at 56 px, placed left of the HUD grid.
- Target lock, `Goggles.RefreshHz` times per second:
  - The nearest combatant to the screen centre inside `Target.LockConeDegrees` and within `Target.MaxRangeStuds`.
  - Visible by a raycast from the camera.
  - Candidates are the children of `workspace.CrosswireBots` and `workspace.CrosswireDummies`, plus other players' characters.
  - Write it with `CreatorClient.setTarget(model)`.
- FREEZE / DETONATE / TRACK call `CreatorClient.action("Freeze", target, CreatorClient.freezeSeconds())`, `("Detonate", target)` and `("Track", target)`.
- Keys: `Keys.Goggles`, `Keys.ZoomIn`, `Keys.ZoomOut`, `Keys.Freeze`, `Keys.Detonate`, `Keys.Track`.
- `CreatorClient.setGogglesOpen(on)`.
- Close on death, CreatorMode off, Goggles off, or `FlowController.view()` leaving Match/HQ.

### 4.6 HandCombatController (`src/client/Controllers/HandCombatController.luau`, hands; D16)

```lua
function HandCombatController.init()
function HandCombatController.start()
function HandCombatController.active(): boolean   -- isOn("HandCombat") and alive and view == "Match" or "HQ"
```
- While active, call `ViewmodelController.setHandsMode(true)`. The arms show and the held weapon is hidden. Stopping restores it.
- Punch: LMB, `Keys.Punch` pad, or the HUD PUNCH button.
  - Client combo state: index 1..4, window `HandCombat.ComboWindowSeconds`.
  - Plays `ViewmodelController.punch(side, kind, Combo[i].seconds)`; jab is left, cross is right, the uppercut is right. Camera kick goes through `CameraController.kick(HandCombat.CameraKick[kind])`.
  - Sends `CreatorClient.action("Punch", camera.CFrame.LookVector, i)`.
- HandShot: RMB, F, or the HUD HAND SHOT button. Holding repeats at `Shot.PerSecond`.
  - Plays `ViewmodelController.handShot(side)`.
  - Sends `CreatorClient.action("HandShot", (ViewmodelController.handMuzzle() or camera.CFrame).Position, camera.CFrame.LookVector)`.
  - CreatorFx draws the tracer from the server broadcast. The local client may draw a predicted tracer immediately and drop the echo with the same origin within 0.2 s.
- Binds through ContextActionService at `High + Fly.ActionPriorityOffset` and sinks LMB, RMB and F only while active. The normal fire and ADS are also gated in WeaponController (A1, section 5.2).

### 4.7 CreatorFx (`src/client/Controllers/CreatorFx.luau`, domain)

```lua
function CreatorFx.init()
function CreatorFx.start()    -- Net.event("CreatorFx").OnClientEvent:Connect(dispatch)
function CreatorFx.quality(): number  -- 1 on desktop, Fx.PhoneScale on touch; scales arc / shard / particle counts
```
- Draws every kind in section 2.6. All parts are `Anchored`, `CanCollide=false`, `CanQuery=false`, `CanTouch=false`, and live in a client-created folder `workspace.CreatorFxClient` that the server never sees.
- Caps:
  - At most `Fx.MaxActiveEffects` effects alive. The oldest is ended when over.
  - At most `Fx.MaxParts` parts in the folder.
  - Pooled arc and shard parts (`Fx.PoolSize`).
- Domain visuals:
  - Black glass obelisk (`Domain.ObeliskHeight`) with neon crimson cracks. It rises over `Domain.ObeliskRiseSeconds` and floats by `Domain.ObeliskFloat`.
  - `Fx.DomainRings` crimson rings expanding to the radius.
  - `Fx.DomainArcs` animated crimson slash arcs, each living `Fx.ArcLifeSeconds`, spawned at random points inside the radius until `endsAt`.
  - A cyan dome shimmer (`ForceField`-material sphere, transparency 0.85) around the caster and every ally of `team` inside the radius.
- `Shake`: `CameraController.addCinematicSource("CreatorShake", fn)` returns a remover; call it after `seconds`.
- Reduce motion: when `Setting_reduceMotion` is true, skip shake and halve arcs.

### 4.8 ShopExtras (`src/client/Controllers/ShopExtras.luau`, shop; D18 overlay)

```lua
function ShopExtras.init()
function ShopExtras.start()   -- watches PlayerGui.ChildAdded / existing children for the two modals
```
The overlay finds the shop instances by name. When anything is missing, it is a safe no-op and adds nothing.

**Storefront** (`PlayerGui.Modal_Storefront.Panel.Body`):
- Item identity: `Body.Details.ItemName.Text`, already `string.upper(displayName)`. Match it against `string.upper(item.displayName)` over `Progression.ShopCatalog`.
- STATS round button: parent `Body.Details`, name `CreatorStatsButton`, ZIndex above siblings.
  - Desktop: 30x30 at `UDim2.fromOffset(226, 5)`.
  - Touch: 40x40 at `(216, 2)`.
  - On mount, shrink `Details.Rarity` width to 200. On touch, also shrink `Details.ItemName` width to 196. Restore both when the overlay is removed.
- Action row: parent `Body.Showroom`, Frame `CreatorActionRow`, x 120..378 (three buttons of about 82 px, 6 px gaps).
  - Desktop: height 34 at y 188.
  - Touch: height 44 at y 180.
  - This stays clear of `Index` (x 15-115) and `Mode` (x 384-476).
  - Buttons: `[IN ACTION] [STATS] [EQUIP NOW]`.
- CREATOR tab:
  - Parent `Panel` (not Body), name `CreatorTab`, label `CREATOR`, magenta stroke.
  - x = `Body.Position.X.Offset + Navigation.Position.X.Offset + max(child.Position.X.Offset + child.Size.X.Offset)`, plus 3 px. That is the right edge of the Navigation buttons.
  - Width = `min(96, closeLeft - 3 - x)`, where `closeLeft = Panel.Size.X.Offset - 4 - 44`. If the width is below 44, place the tab at Body `(544, 0)` instead, 44 px wide.
  - y = 5, height 41.
  - Visible only while `CreatorClient.isEnabled()`. It opens `CreatorShop.open()`, and `CreatorClient.CreatorShopRequested` also opens it.

**Armory** (`PlayerGui.Modal_BlacklineArmory.Panel.Body`):
- Item identity: `Body.Detail.ItemName.Text`, which is rich text.
  - Strip tags (`gsub("<[^>]->", "")`), unescape `&amp; &lt; &gt; &quot; &apos;`, trim, and drop a trailing `"/"` and the whitespace before it.
  - Compare upper-case with displayName.
- STATS button: parent `Body.Detail`, 30x30 (touch 36x36), at `UDim2.new(1, -44, 0, 3)` with anchor (1,0). That is directly left of the `Wishlist` star, which is 36x36 at (1,-2,0,3).
- Action row: parent `Body.Preview` (the view root from `Preview.new`), anchor (0.5,1), position `UDim2.new(0.5, 0, 1, -6)`, height 34 (touch 44). This is below the `Step` chip, which sits at (0,6,1,-54) with height 32.
- Equip label fix (D17): hook `Body.Detail.Primary`'s TextLabel `Text` changes. When the text is exactly `"EQUIP  ·  NEXT SPAWN"` and a live swap is allowed now, replace it with `"EQUIP NOW"`. A live swap is allowed when `Loadout_CombatUntil <= now` and `Loadout_SwapReadyAt <= now` and the player is alive.

**Row behaviour** (both shops). Buttons are hidden when they do not apply.
- `IN ACTION`:
  - Shown for creatures (pets), melee items with a power, gadgets and creator items. Never for guns.
  - Calls `ActionPreview.open(ActionPreview.specFor(itemId))`.
  - While the preview is open, hide the shop's own animated viewport: Storefront `Showroom.CompanionStage` or `Showroom` ViewportFrames; Armory `Body.Preview.Viewport`. Restore them on close. Only one animated viewport runs at a time.
- `STATS`: `StatsPopup.openId(itemId)`. Hidden when `ItemStats.forId` returns nil.
- `EQUIP NOW`:
  - Shown for owned items (`Progression.owns(ownedSet, id)`) that can be equipped (`Weapon`, `Melee`, `Gadget`). The owned set comes from the same LocalPlayer attribute the shops read.
  - Non-creators: `Net.event("ShopEquip"):FireServer(itemId)`.
  - Creators (`CreatorClient.isEnabled()`): `CreatorClient.action("EquipNow", slot, itemId)`. The slot is the item's `slot` (`Gadget` maps to `Gadget1`).
- Cleanup: every overlay instance is destroyed and every connection is disconnected when the modal is destroyed (`AncestryChanged`) or its ScreenGui is disabled.

### 4.9 ItemStats (`src/shared/ItemStats.luau`, shop; pure)

Allowed requires, through `local Shared = script.Parent`, and nothing else:
- `Shared.Config`
- `Shared.Weapons.Registry`
- `Shared.Weapons.Powers`
- `Shared.Weapons.Gadgets`
- `Shared.PortWildlife`
- `Shared.CreatorConfig`
- `Shared.CreatorCatalog`

No services and no Instances.

```lua
export type Line = { label: string, value: string, bar: number? }   -- bar 0..1 (clamped 0.04..1 like Progression.statBars)
export type Section = { title: string, lines: { Line } }
export type Kind = "Weapon" | "Melee" | "Gadget" | "Companion" | "Creator"
export type Stats = { id: string, kind: Kind, name: string, sections: { Section } }
function ItemStats.forId(id: string): Stats?   -- Registry id | Gadgets id | "pet_<Name>" | "<name>" creature | CreatorCatalog id
function ItemStats.weapon(def: any): Stats
function ItemStats.melee(def: any): Stats
function ItemStats.gadget(def: any): Stats
function ItemStats.companion(name: string): Stats?   -- "Aerie" | "Buoy" | "Brineback" | "Cairn"
function ItemStats.creator(entryId: string): Stats?
function ItemStats.ttk(def: any, health: number): (number, number)  -- (shots, seconds) at close range, body shots
```

Exact numbers:
- **Weapons** (`fireMode ~= "Melee"`):
  - DAMAGE: `damage` (`"8 x 9"` when `pellets > 1`). Bar is perShot / `Stats.Damage`.
  - HEADSHOT: `"x" .. headMultiplier`.
  - FIRE RATE: `rpm .. " RPM"`.
  - MAGAZINE: `def.magazine`. Registry already applies `Config.Ammo.MagazineSize`. Reserve is shown as `"INF"` when `Registry.unlimitedReserve()`, else `Registry.reserveOf(def)`.
  - RELOAD: `"%.1f s"`.
  - RANGE: full damage to `falloffStart / StudsPerMeter` m, `falloffMin * 100`% at `falloffEnd / StudsPerMeter` m.
  - TTK vs `Stats.TtkHealth`: `shots = ceil(H / (damage * max(pellets, 1)))`, `seconds = (shots - 1) * 60 / rpm`. A reload is added when shots exceed the magazine.
  - MOBILITY: `moveSpeed` as `"x1.00 (16.0 studs/s)"`, using `Config.Match.WalkSpeed`.
- **Melee:**
  - DAMAGE per swing.
  - SWING SPEED: `60 / melee.swingSeconds` per minute.
  - REACH: `melee.range` studs.
  - POWER: from `Powers.forWeapon(id)`: `displayName`, `cooldown` s, `damage`, and radius or length in metres.
- **Gadgets:**
  - COOLDOWN `cooldown` s (`"charges only"` when it is 0 and charges are set).
  - DURATION `duration`.
  - CHARGES `charges`.
  - Plus `range`, `health`, `healAmount` and `revealSeconds` when present.
- **Companions:**
  - The role line is the description text used by the Storefront: Aerie "Ride / Sky Sight / Slam", Buoy "Radar / Wall Climb / Rope", Brineback "Venom / Crystal Stomp / Death Cloud", Cairn "Charge / Horn Strike / Violet Gaze".
  - HEALTH `Health[name]`, LIVES `Lives`, RESPAWN `Respawn` s.
  - Ability lines from PortWildlife keys. Verify each mapping against `PortWildlifeSystem.luau` before you ship:

| Companion | Ability lines (PortWildlife keys) |
|---|---|
| Aerie | Slam `SlamDamage` dmg, lift `LiftHeight` / `LiftTime`, catch radius `CatchRadius`; Sky Sight `Vision` studs; flight `FlightSeconds` s |
| Buoy | Radar radius `Radius`, every `ScanPeriod` s for `ScanDuration` s; Wall Climb `ClimbTime` s; Rope `RopeTime` s |
| Brineback | Venom `PoisonDamage` per `PoisonInterval` s, radius `PoisonRadius`; Crystal Stomp `StompDamage` dmg, radius `StompRadius`, cooldown `StompCooldown` s; Death Cloud `DeathDamage` dmg, radius `DeathRadius` |
| Cairn | Charge speed `ChargeSpeed`, radius `ChargeRadius`; Horn Strike `HornDamage`; Violet Gaze `GazeDamage` dmg, range `GazeRange`, cooldown `GazeCooldown` s; Bite `Bite` / `BiteRange` (if Cairn's) |

  - Shared: command cooldown `Cooldown` s; per-level upgrade `+Upgrade*100`% (levels at XP `Level2` / `Level3`).
- **Creator items:** the `stats` lines from `CreatorCatalog.get(id)`.

### 4.10 StatsPopup (`src/client/UI/StatsPopup.luau`, shop)

```lua
function StatsPopup.open(stats: ItemStats.Stats)
function StatsPopup.openId(id: string): boolean
function StatsPopup.close()
function StatsPopup.isOpen(): boolean
```
- `Kit.modal("CreatorStats", { title = stats.name .. "  /  STATS", exclusive = false, displayOrder = Ui.PopupDisplayOrder })`.
- One row per line: label, value and an optional bar.
- Scrolls when it is taller than the panel. 44 px close target. Compact on touch.

### 4.11 ActionPreview (`src/client/UI/ActionPreview.luau`, shop)

```lua
export type PreviewSpec = { kind: "Creature", name: string } | { kind: "Melee", itemId: string }
	| { kind: "Gadget", itemId: string } | { kind: "Creator", entryId: string }
function ActionPreview.specFor(itemId: string): PreviewSpec?   -- nil for guns, cosmetics and unknown ids
function ActionPreview.open(spec: PreviewSpec)                 -- closes any previous preview first
function ActionPreview.close()
function ActionPreview.isOpen(): boolean
```
- Modal `Kit.modal("CreatorPreview", { title = "IN ACTION", exclusive = false, displayOrder = Ui.PopupDisplayOrder })`. It holds exactly one ViewportFrame plus a WorldModel. Rendering is driven by one RenderStepped connection, disconnected on close.
- **Creature:**
  - Build with `StoreArt.model(name)`, or fall back to `PortFauna.create(name, nil)`.
  - Loop: a slow turn plus `PortMotion.animate(model, cf, angle)` (wings and legs).
  - If `Controllers.CompanionClips` or `UI.CompanionRig` exist (`FindFirstChild`; they are absent on this branch), use them instead.
  - A 2D glow overlay: ImageLabels or Frames with a UIGradient over the eye screen positions, from `camera:WorldToViewportPoint` of parts named in `Eyes.PartNames`. Coloured with `Eyes.Colors[name]`.
- **Melee:** `Preview.new(viewportParent, size, pos, { hideModeToggle = true })` from `Screens.Armory.Preview`, then `view:show(itemId)` and `view:setActive(true)`. This reuses its power demo loop. The view is destroyed on close.
- **Gadget:** the same as Melee. The Preview demo kinds already cover drone, charge, decoy and ghost.
- **Creator:** a procedural loop per `previewKind` (section 6.2). A mannequin of 6 boxes plus simple effect parts, for example:
  - Fly: the mannequin rises and banks.
  - Domain: a mini obelisk and crimson arcs.
  - Freeze: an ice shell.
  - Detonate: a glyph ring and a burst.
  - Slash: an arc cuts a box in two using `PlaneSplit.split`.
  - HandCombat: jab, jab, cross, uppercut.
  - Goggles: the 2D overlay mock.
- Compact layout on touch. The ViewportFrame is destroyed on close.

### 4.12 CreatorShop (`src/client/UI/CreatorShop.luau`, shop)

```lua
function CreatorShop.open()
function CreatorShop.close()
function CreatorShop.isOpen(): boolean
```
- Modal `Kit.modal("CreatorShop", { title = "CREATOR ONLY", exclusive = false, displayOrder = Ui.PopupDisplayOrder - 1 })`.
- A grid of `CreatorCatalog.Entries` grouped by category. Each card shows name, description and these buttons:
  - `[IN ACTION]`: `ActionPreview.open({ kind = "Creator", entryId = id })`.
  - `[STATS]`: `StatsPopup.openId(id)`.
  - `[TOGGLE ON/OFF]` when the entry has `toggleId`, through `CreatorClient.toggle`. Otherwise `[USE]` when it has `actionId` and no arguments are needed.
- No prices, no currency and no purchase path. It refuses to open when `not CreatorClient.isEnabled()`.

### 4.13 PlaneSplit (`src/shared/Util/PlaneSplit.luau`, domain; pure)

It uses only `Vector3`, `CFrame` and `math`. No requires and no Instances.
```lua
export type Axis = "X" | "Y" | "Z"
export type Box = { cframe: CFrame, size: Vector3 }
export type Split = { a: Box, b: Box, axis: Axis, localNormal: Vector3, worldNormal: Vector3, offset: number }
function PlaneSplit.snapAxis(cframe: CFrame, worldNormal: Vector3): (Axis, Vector3, Vector3)
	-- closest local axis to the normal; returns axis, signed local unit vector, its world direction
function PlaneSplit.split(cframe: CFrame, size: Vector3, planePoint: Vector3, planeNormal: Vector3, minThickness: number): Split?
	-- d = local offset of planePoint along the snapped axis (cframe:PointToObjectSpace);
	-- nil when |d| > half - minThickness (no piece would be thick enough);
	-- a = piece on the +worldNormal side, b = the other; a.size + b.size along the axis == size along it (volume preserved);
	-- both keep cframe.Rotation; centres move only along the snapped axis
function PlaneSplit.upperIndex(split: Split): "a" | "b"    -- higher centre Y; ties -> "a"
function PlaneSplit.tilt(planeNormal: Vector3, snappedWorldAxis: Vector3): number  -- radians between them (0..pi/2, sign-free)
function PlaneSplit.slideDirection(planeNormal: Vector3, snappedWorldAxis: Vector3): Vector3
	-- unit direction down the true cut plane (gravity projected onto the plane); Vector3.zero when tilt ~ 0
function PlaneSplit.faceCFrame(split: Split): (CFrame, Vector2) -- the cut face (centre on the plane, facing worldNormal) and its size
function PlaneSplit.volume(size: Vector3): number
```

### 4.14 EyeRestore (`src/shared/Util/EyeRestore.luau`, equip; D21b)

```lua
function EyeRestore.apply(model: Instance, color: Color3?, creatureId: string?): number  -- returns the number of parts restored
```
- For every BasePart descendant whose `Name` is in `Eyes.PartNames` (`Glow`, `Eye`, `EyeL`, `EyeR`, `Lens`, `Scanner`):
  - Set `Material = Neon` and `Color = color or Eyes.Colors[creatureId or model.Name] or Eyes.Colors.Default`.
  - Add one `PointLight` named `Eyes.LightName` (`Range = Eyes.LightRange`, `Brightness = Eyes.LightBrightness`, `Shadows = false`) unless one exists. The light goes only on the first restored part of each model, which keeps the light count down.
- Idempotent.
- Requires `script.Parent.Parent.CreatorConfig` only.
- Does not re-implement Violet Gaze or the shop art eye restore.

### 4.15 CreatorCatalog (`src/shared/CreatorCatalog.luau`, core)

```lua
export type Category = "Movement" | "Targeting" | "Combat" | "World"
export type PreviewKind = "Fly" | "Speed" | "Jump" | "Dodge" | "OneShot" | "Goggles" | "Freeze" | "Detonate" | "Track"
	| "Betrayal" | "Domain" | "Slash" | "HandCombat" | "Burst" | "NoCooldowns" | "Shield"
export type StatLine = { label: string, value: string, bar: number? }
export type Entry = { id: string, name: string, description: string, category: Category, previewKind: PreviewKind,
	toggleId: string?, actionId: string?, hudAbility: string?, order: number, stats: { StatLine } }
CreatorCatalog.Entries: { Entry }             -- ordered by `order`
function CreatorCatalog.get(id: string): Entry?
function CreatorCatalog.forToggle(toggleId: string): Entry?
function CreatorCatalog.forAction(actionId: string): Entry?
```
It requires `script.Parent.CreatorConfig` only. Stat values are built from CreatorConfig when the module loads, so they can never disagree with the server. The entries are in section 6.2.

---

## 5. Quiet-file hooks (exact functions, lines at 5760971, owner)

### 5.1 WeaponSystem.luau (targeting)

| Where | Change |
|---|---|
| after `setDownHook` (138-140) | `export type DamageModifier = (attacker: Player?, victim: Model, damage: number, weaponId: string?) -> (number, boolean)`; `local damageModifier: DamageModifier? = nil`; `function WeaponSystem.setDamageModifier(fn: DamageModifier?) damageModifier = fn end` |
| `damageCharacter` (427), after the ForceField block (443-446), before the Downed finish (449) | `local bypass = false`. If `damageModifier` is set: `local ok, n, b = pcall(damageModifier, shooter, character, amount, weaponId)`. If ok and `n` is a finite number, `amount = math.max(0, n)` and `bypass = b == true`. If `amount <= 0`, `confirm(shooter, "Shielded")` and `return false`. |
| `damageCharacter` Armor block (455-467) | wrap it in `if not bypass then ... end` |
| `damageCharacter` downHook line (470) | `local downed = not bypass and before - amount <= 0 and downHook ~= nil and downHook(character, victim)` |
| new local `isFrozen(model: Model): boolean` near `aliveCharacter` | `local t = model:GetAttribute("FrozenUntil"); return typeof(t) == "number" and t > workspace:GetServerTimeNow()` |
| `aliveCharacter` (297-311) | add `and not isFrozen(character)` to the condition. A frozen player cannot fire, reload or swing. |
| `shotParams(shooterTeam, shooterCharacter, betrayed: boolean?)` (313) | when `betrayed`, skip the teammate exclusion loops (players and npc folders). Still exclude cosmetic, runtime, the shooter and friendly drones. |
| `WeaponSystem.npcFire` (564-587) | `if isFrozen(shooterModel) then return nil end`; `local betrayed = shooterModel:GetAttribute("Betrayed") == true`; pass `betrayed` to `shotParams`; pass `ignoreTeam = if betrayed then true else nil` to `damageCharacter`. |
| new getters for equip, after `gadgetUsed` (1031) | see below |

```lua
-- [Creator/equip] Per-life ammo memory. (nil, 0, 0) when that slot is empty or the player is unarmed.
function WeaponSystem.heldAmmo(player: Player, slot: Registry.Slot): (string?, number, number)
-- Writes ammo/reserve back only when state.held[slot].def.id == id; clamps ammo to 0..def.magazine and
-- reserve to 0..Registry.reserveOf(def); cancels a reload in progress; sendState. Returns false otherwise.
function WeaponSystem.setHeldAmmo(player: Player, slot: Registry.Slot, id: string, ammo: number, reserve: number): boolean
```

### 5.2 WeaponController.luau (movement, including addition A1)

| Where | Change |
|---|---|
| new locals near the top | `creatorSpeedMul(): number`: when the LocalPlayer has `CreatorMode` and `Creator_SuperSpeed`, `math.clamp(Creator_SpeedMul or Speed.Default, Speed.Min, Speed.Max)`, else 1. `handsActive(): boolean`: `CreatorMode` and `Creator_HandCombat`. `frozen(): boolean`: the character's `FrozenUntil > workspace:GetServerTimeNow()`. |
| `step` speed block (779-800, `local speed = Config.Match.WalkSpeed * moveDef.moveSpeed`) | Multiply by `creatorSpeedMul()` after `speed *= slowFactor()`. Add `if frozen() then speed = 0 end`. Add an `elseif h and alive and creatorSpeedMul() > 1 then` branch for no `moveDef` (HQ unarmed): `speed = Config.Match.WalkSpeed * creatorSpeedMul()`, written the same way (0.05 threshold). |
| fire gate (822, `if alive and firing and not sprinting then`) | `if alive and firing and not sprinting and not handsActive() then` |
| `refreshCamera` (264-273) | aim is treated as false while `handsActive()`, so ADS never zooms with hands |

### 5.3 CameraController.luau (targeting)

| Where | Change |
|---|---|
| state near line 88 | `local zoomFov: number? = nil; local zoomSensitivity: number? = nil`; `local cinematicSources: { [string]: CinematicSource } = {}` |
| new API | `function CameraController.setZoomOverride(fov: number?, sensitivity: number?)`: fov is clamped 1..120 (nil clears); calls `applyMouseSensitivity()` |
| `setCinematicSource` (245) | becomes `cinematicSources.Default = source`. The behaviour for PowerCinematics is unchanged. |
| new API | `function CameraController.addCinematicSource(name: string, source: CinematicSource): () -> ()` stores `cinematicSources[name] = source` and returns a remover that clears it only if it is still the same function |
| `applyMouseSensitivity` (127) | in Match and HQ, when `zoomSensitivity` is set, `value = zoomSensitivity` (it wins over ADS) |
| render step FOV target (431, `local target = if aimActive then aimFov else baseFov()`) and the HQ branch's `baseFov()` blend | `local target = if zoomFov then zoomFov elseif aimActive then aimFov else baseFov()`. The zoom override wins over `WeaponController.refreshCamera`'s `setAim`. Touch look scale: multiply `aimScale` by `zoomSensitivity` when it is set. |
| cinematic block (466-478) | iterate `cinematicSources` in sorted key order; `pcall` each; compose offsets (`cam.CFrame *= offset`) and sum fov; clamp the total to ±30; write `cinematicFov` / `cinematicWritten` once |

### 5.4 StatusSystem.luau (targeting)

| Where | Change |
|---|---|
| `export type Status` (25) | `"Slowed" \| "Frozen"` |
| constants | `local FROZEN_MAX = CreatorConfig.Freeze.MaxSeconds` (15); require `Shared.CreatorConfig` |
| `apply` (110-151) | Accept `"Frozen"`. Duration is `min(seconds, FROZEN_MAX)`. `FrozenUntil = max(existing, now + duration)`. Before anchoring, record the root's network owner (`root:GetNetworkOwner()`), the humanoid WalkSpeed and JumpPower, and whether the root was anchored. Then `root.Anchored = true`, `WalkSpeed = 0`, `JumpPower = 0`, and schedule a token-guarded clear (same pattern as Slowed). |
| `clear(character, status?)` (65) | For `"Frozen"` or nil: `FrozenUntil = nil`. Restore anchored state, WalkSpeed and JumpPower. Restore network ownership: a player character gets `root:SetNetworkOwner(player)`; otherwise the recorded owner (`nil` means the server). Then `untrack`. |
| new | `function StatusSystem.isFrozen(character: Model): boolean` |
| `init` | No change. Death, respawn, FlowState and phase already call clear and clearAll, which now also cover Frozen. |

### 5.5 BotSystem.luau (targeting)

| Where | Change |
|---|---|
| new module state and API | `local betrayalFilter: ((bot: Model, candidate: Model) -> boolean)? = nil`; `function BotSystem.setBetrayalFilter(fn)` |
| `enemiesOf(team)` (378-395) | Becomes `enemiesOf(team, self: Model?)`. When `self` and `self:GetAttribute("Betrayed") == true`, also add same-team living combatants other than `self` for which `betrayalFilter == nil or betrayalFilter(self, candidate)`. Callers at 443 (`acquireTarget`), 559, 575 (`maybeUseSwitch`) and 593 (`huntGoal`) pass the bot's model. |
| `shoot` (488) | return nil when the bot model is frozen (`FrozenUntil > now`) |
| `step(bot)` (1053), right after the `if not live` block (~1061) | when frozen: `humanoid:MoveTo(root.Position)` and `return`. This also skips `tacticalStep` and `botTryCast`. |
| unchanged | `bot.team` and `CrosswireTeam` are never flipped |

### 5.6 CoreSystem.luau (movement)

| Where | Change |
|---|---|
| `step` carrier speed check (265-286) | `local creator = c.player ~= nil and c.player:GetAttribute("CreatorMode") == true`. Then `if creator or (typeof(devMove) == "number" and now - devMove < 1) then devCarry = true ...` (same branch as dev moves). |
| `nearestTaker` (212-236) | skip combatants whose `player` has `CreatorMode == true` while `Permissions.sessionKind() == "Public"` (`require(script.Parent.Permissions)`). Creators never carry the Core on public servers. |

### 5.7 MeleeAbilitySystem.luau (movement)

| Where | Change |
|---|---|
| new state and API | `local cooldownHook: ((Player) -> number)? = nil`; `function MeleeAbilitySystem.setCooldownScaleHook(fn: ((Player) -> number)?)` |
| `onRequest` (966-994), last line `accept(caster, s, power, aimOf(aimArg), nil, 1)` | `local scale = 1; if cooldownHook then local ok, v = pcall(cooldownHook, player); if ok and typeof(v) == "number" and v == v then scale = math.clamp(v, 0, 1) end end`, then `accept(..., scale)` |
| `resolveDash` (765-772) | Extract `function MeleeAbilitySystem.grantPhase(model: Model, seconds: number)`: the ForceField named `Powers.PhaseShieldName`, `Visible=false`, `Debris:AddItem`, and `model:SetAttribute("PhaseUntil", now() + seconds)`. resolveDash calls it, so its behaviour is unchanged. |
| new API | `function MeleeAbilitySystem.clearCooldowns(player: Player)` = `clearPlayer(player, false)` (997) |

### 5.8 ViewmodelController.luau (hands)

| Where | Change |
|---|---|
| new state | `handsMode = false`; per-arm punch timelines |
| new API | `function ViewmodelController.setHandsMode(on: boolean)`: hides the weapon model (`LocalTransparencyModifier = 1` on its parts, or unparent it) and shows both arms in a guard pose; off restores the weapon |
| new API | `function ViewmodelController.handsMode(): boolean` |
| new API | `function ViewmodelController.punch(side: "Left" \| "Right", kind: "Jab" \| "Cross" \| "Uppercut", duration: number)`, a timeline like `swing`/`swingPose` (458/477) |
| new API | `function ViewmodelController.handShot(side: "Left" \| "Right")`, a palm-forward recoil pose |
| new API | `function ViewmodelController.handMuzzle(): CFrame?`, the world CFrame of the right palm, or nil |
| `step(dt, ctx)` (572) | When `handsMode`, render the arms with `placeArm` (202) even when `def == nil`. The `visible` and camera checks still apply. Skip weapon placement and recoil. |

### 5.9 MatchSystem.luau (domain)

| Where | Change |
|---|---|
| requires | `local Signal = require(Shared.Util.Signal)`; `local Gate = require(script.Parent.Parent.Creator.Gate)` |
| new signals | `MatchSystem.MatchStarting = Signal.new()` with `(matchIndex: number)`; `MatchSystem.WorldReset = Signal.new()` with `(reason: "MatchEnd" \| "Setup" \| "Start")` |
| `resetWorld()` (160-166) | Becomes `resetWorld(reason: string)`. After `Environment.reset()`: `MatchSystem.WorldReset:Fire(reason)`. |
| callers | `endMatch` (172) `resetWorld("MatchEnd")`; `setupArena` (185) `resetWorld("Setup")`; `start` (391) `resetWorld("Start")` |
| `runMatch` (196) | after `State.set("MatchIndex", matchIndex)`: `MatchSystem.MatchStarting:Fire(matchIndex)` |
| TDM scoring in `init` (377-385) | The handler takes the 4th argument: `function(shooterTeam, shooterName, victimTeam, attacker)`. Return early when `Gate.isCreatorKill(attacker)`. |

Note: `resetWorld("MatchEnd")` runs before SessionSystem awards results. That is why Gate resets on `MatchStarting`, not on `WorldReset`.

### 5.10 Reward gates (core)

All of these require `script.Parent.Parent.Creator.Gate`.

| File | Where | Change |
|---|---|---|
| RewardSystem | `payKill(player, victim)` (218) | first line: `if Gate.rewardsBlocked(player) then return end` |
| RewardSystem | `award(sessionKey, results)` (265-430), per-player loop, before the profile update | If `Gate.rewardsBlocked(player)`: build the same zero Award as the "already granted" branch (298-313), with no `DataService.update` and no `LeaderboardService.recordMatch`, and continue. Keep the dedupe bookkeeping so `/cwreward` stays idempotent. |
| StatsSystem | `onDamaged(attacker, ...)` (227) | `if Gate.isCreatorKill(attacker) then return end` |
| StatsSystem | `onEliminated(..., attacker, victimCharacter, victimPlayer, weaponId)` (247) | If `Gate.isCreatorKill(attacker)`: drop the victim's damage-log entries, and return before counting the kill, the death, `KillCounted:Fire` (258) and assists. |
| ContractSystem | `recordMatch` (135) loop | `if Gate.rewardsBlocked(player) then continue end` |
| AchievementSystem | `bump` (145), `onKill` (159), `recordMatch` (195) loop | `bump` and `onKill` return when `Gate.rewardsBlocked(player)`; `recordMatch` skips blocked players. `settle` is unchanged: it only pays what is already due. |
| MasterySystem | `start` KillCounted handler (95) | `if Gate.rewardsBlocked(player) then return end` before `addXp` |
| SeasonSystem | `settle(player, extraXp)` (76) | after `pending[player] = nil`: `if extraXp == nil and Gate.rewardsBlocked(player) then return {} end`. All XP sources are gated already; this is defensive. |
| DevCommands | `makeDummy` (117-137) | export it: `DevCommands.makeDummy = makeDummy` (signature `(enemy: string, name: string, position: Vector3) -> Model`). No other change. DevCommands stays Studio-gated in `init`. |

### 5.11 LoadoutSystem.luau (equip, D17 for everyone)

| Where | Change |
|---|---|
| new state | `combatAt: { [Player]: number }`, `swapAt: { [Player]: number }`, `ammoMemory: { [Player]: { [string]: { ammo: number, reserve: number } } }` |
| `init` (404) | `WeaponSystem.Damaged:Connect(function(attacker, _, victim) ... end)` marks `combatAt` for a Player attacker and a Player victim. Writes `Loadout_CombatUntil` (throttled by `Equip.AttributeThrottleSeconds`). CharacterAdded clears `ammoMemory[player]` (new life). PlayerRemoving clears all three. |
| new local `canSwapLive(player)` | The player is deployed (`FlowState == "InMatch"` or Studio nil), alive, `State.isCombatLive()`, `now - combatAt >= Equip.OutOfCombatSeconds`, `now >= swapAt`, and the character has no `Downed`, `BellvineHeld`, `DragonRider` or `FrozenUntil > now`. |
| `selectWeapon` (188-218) | Keep the existing path when `canSwapNow`. Otherwise, if `canSwapLive(player)`: remember the current slot's ammo (`WeaponSystem.heldAmmo`) under its weapon id, `WeaponSystem.setLoadout(player, id)`, and if `ammoMemory[player][id]` exists, `WeaponSystem.setHeldAmmo(...)`. Set `swapAt = now + Equip.SwapCooldownSeconds` and `Loadout_SwapReadyAt`. Return ok with no note. Otherwise the existing NEXT_SPAWN path. |
| `selectGadget` (236-274) | Under `canSwapLive`, write it now (`writeGadget`) instead of queuing. Otherwise unchanged. |
| new API | `function LoadoutSystem.selectNow(player: Player, slot: string, id: string): (boolean, string?)`. Creators only (Equip handler): no ownership, combat, live or cooldown checks. Weapons go through `setLoadout` plus ammo memory; gadgets go through `writeGadget`. Writes the profile only when the item is owned. |

The first time a weapon is drawn in a life it gets a full magazine (`newHeld`). Swapping back restores the remembered ammo and never refills it.

### 5.12 LoadoutController.luau (equip)

| Where | Change |
|---|---|
| `noteState()` (169-180) | In a match during live combat: `"EQUIPS NOW"` when alive, `Loadout_CombatUntil <= now` and `Loadout_SwapReadyAt <= now`. `"IN COMBAT - EQUIPS IN Ns"` when only combat blocks it. `"APPLIES ON NEXT SPAWN"` when dead. Outside live play, unchanged. Re-evaluate on those attribute changes and every 0.5 s while the panel is open. |

### 5.13 RoofGnawerModel.luau (equip, D21a)

| Where | Change |
|---|---|
| `importedVisual(root, visual)` (274-293), after `copy.Parent = visual` | `EyeRestore.apply(copy, CFG.EyeColor, "RoofGnawer")`. If it restored 0 parts and the copy has a BasePart named `Head` (`copy:FindFirstChild("Head", true)`): create two Neon parts `EyeL` and `EyeR` (0.5, 0.32, 0.2), `CastShadow=false`, at `head.CFrame * CFrame.new(±0.62, 0.25, -1.31)`, welded to the head, `CanCollide`, `CanQuery` and `CanTouch` false, `Massless`. Always add a `PointLight` named `EyeGlow` (Range 8, Brightness 1.4, Color `CFG.EyeColor`) to the `Head` part, or to `root` if there is none. RoofGnawerController 439 dims `Head.EyeGlow`. |

---

## 6. Tuning and catalog

### 6.1 `src/shared/CreatorConfig.luau` (core writes this verbatim; other packages only read)

```lua
--!strict
-- CREATOR MODE tuning (docs/blackline/CREATOR_MODE.md). Every creator-mode number lives here.
-- Replicated: never put authorization data (UserIds) in this file.

local CreatorConfig = {}

CreatorConfig.AllowPublicServers = true
CreatorConfig.GroupRankMin = 254

CreatorConfig.MasterToggle = "CreatorMode"
CreatorConfig.AllToggle = "All"
CreatorConfig.ToggleIds = { "Fly", "SuperSpeed", "SuperJump", "Dodge", "OneShot", "Goggles", "Betrayal", "Domain",
	"BuildingSlash", "HandCombat", "OverloadBurst", "NoCooldowns", "Shielded" }
CreatorConfig.ActionIds = { "Freeze", "Detonate", "Track", "DomainCast", "Slash", "Burst", "Punch", "HandShot", "Dodge",
	"EquipNow", "Restore", "QuickReset", "QuickHeal", "SpawnDummy", "ClearEffects", "Recharge", "SpawnCreature",
	"ClearCreatures", "SetSpeed", "SetFreezeSeconds" }
CreatorConfig.ActionRequires = { DomainCast = "Domain", Slash = "BuildingSlash", Burst = "OverloadBurst",
	Punch = "HandCombat", HandShot = "HandCombat", Dodge = "Dodge" }
CreatorConfig.SettingActions = { SetSpeed = true, SetFreezeSeconds = true } -- never flip a match to a test session

CreatorConfig.Remote = {
	TogglesPerSecond = 10,
	ActionsPerSecond = 30,
	MaxIdLength = 32,
	OriginToleranceStuds = 12,
	DirectionMinMagnitude = 0.5,
	DirectionMaxMagnitude = 1.5,
	DeniedLogSeconds = 5,
	NoticeMinGapSeconds = 1,
}

CreatorConfig.Cooldowns = { -- seconds between accepted uses (NoCooldowns multiplies by NoCooldownsScale)
	Freeze = 0.5, Detonate = 1.2, Track = 0.25, DomainCast = 10, Slash = 0.45, Burst = 4,
	Punch = 0.16, HandShot = 1 / 12, Dodge = 0.9, EquipNow = 0.3, Restore = 2,
	QuickReset = 2, QuickHeal = 0.5, SpawnDummy = 0.5, ClearEffects = 0.5, Recharge = 0.5,
	SpawnCreature = 1, ClearCreatures = 0.5, SetSpeed = 0.05, SetFreezeSeconds = 0.05,
}
CreatorConfig.NoCooldownsScale = 0.1
CreatorConfig.MinIntervalSeconds = 0.05 -- HandShot never goes below 1 / HandCombat.Shot.PerSecond

CreatorConfig.Audit = { MaxEntries = 200, Print = true }

CreatorConfig.Notices = {
	TestSession = "TEST SESSION - NO REWARDS",
	PublicCreator = "CREATOR MODE ON - YOUR REWARDS ARE OFF ON THIS SERVER",
	NotAllowedHere = "Creator mode is off on public servers",
	NeedsMode = "Turn on creator mode first",
	NeedsToggle = "Turn on %s first",
	NoTarget = "No valid target",
	OutOfRange = "Target out of range",
	NoLineOfSight = "No line of sight",
	Policy = "Creator powers only affect bots here",
	Unavailable = "Not available yet",
}

-- Movement ------------------------------------------------------------------------------------
CreatorConfig.Fly = {
	HorizontalSpeed = 64,
	VerticalSpeed = 40,
	Responsiveness = 10, -- velocity blend rate (1 - exp(-dt * k))
	MaxForce = 1e6,
	AlignResponsiveness = 40,
	ActionPriorityOffset = 50, -- Enum.ContextActionPriority.High.Value + this
}
CreatorConfig.Speed = { Min = 1, Max = 4, Default = 2, Step = 0.1 }
CreatorConfig.Jump = { Multiplier = 2.5 }
CreatorConfig.Dodge = { DistanceStuds = 20, DashSeconds = 0.18, IFrameSeconds = 0.3 } -- cooldown: Cooldowns.Dodge

-- Targeting -----------------------------------------------------------------------------------
CreatorConfig.Target = { MaxRangeStuds = 600, LosToleranceStuds = 2.5, LockConeDegrees = 10 }
CreatorConfig.Freeze = { Choices = { 8, 12, 15 }, DefaultSeconds = 12, MaxSeconds = 15 }
CreatorConfig.Detonate = { ChargeSeconds = 0.8, TargetDamage = 1000, SplashRadius = 10, SplashDamage = 60,
	PropRadius = 14, PropDamage = 120 }
CreatorConfig.Track = { Seconds = 20 }
CreatorConfig.OneShot = { Damage = 1000 }
CreatorConfig.Betrayal = { AllowHumansInTestSessions = true }
CreatorConfig.Goggles = {
	Zooms = { 2, 4, 8 },
	DefaultZoomIndex = 1,
	MinFov = 6,
	Sensitivity = { 0.55, 0.32, 0.16 },
	ScanLineCount = 24,
	ScanSpeed = 0.6,
	RefreshHz = 10,
}

-- Domain / cuts / burst -----------------------------------------------------------------------
CreatorConfig.Domain = {
	Name = "SEVERANCE FIELD",
	Radius = 40,
	DurationSeconds = 6,
	TickSeconds = 0.25,
	DamagePerTick = 40,
	CutEveryTicks = 2,
	CutsPerPulse = 2,
	CutsPerCast = 10,
	ShakeIntensity = 0.5,
	ObeliskHeight = 16,
	ObeliskRiseSeconds = 0.6,
	ObeliskFloat = 3,
}
CreatorConfig.Slash = { RangeStuds = 80, WidthStuds = 5, Damage = 85, MaxCuts = 3 }
CreatorConfig.Burst = { Radius = 18, Damage = 70, Knockback = 90, KnockUp = 35, PropDamage = 150 }
CreatorConfig.Cut = {
	MinPartAxis = 1,
	MaxPartAxis = 120,
	MaxPartVolume = 60000,
	MinPieceThickness = 0.4,
	MaxDebris = 60,
	DebrisLifetimeSeconds = 25,
	SupportSearchParts = 40,
	SupportPadding = 0.15,
	SlideTiltDegrees = 10,
	SlideImpulse = 35,
	MaxCutsPerSecond = 8,
	MaxSnapshots = 400,
	FaceGlowSeconds = 1.6,
	SnapshotFolder = "CreatorCutSnapshots",
	DebrisFolder = "CreatorCutDebris",
	ExcludeNamePatterns = { "deck", "shutter", "spawn", "core", "deposit", "boundary", "barrier", "pad" },
	ExcludeAttributes = { "SwitchId", "Skin", "WarningLamp", "Indestructible", "CreatorCutPiece" },
}

-- Hand combat ---------------------------------------------------------------------------------
CreatorConfig.HandCombat = {
	Combo = {
		{ kind = "Jab", side = "Left", damage = 20, seconds = 0.22 },
		{ kind = "Jab", side = "Left", damage = 20, seconds = 0.22 },
		{ kind = "Cross", side = "Right", damage = 30, seconds = 0.3 },
		{ kind = "Uppercut", side = "Right", damage = 45, seconds = 0.42 },
	},
	ComboWindowSeconds = 0.7,
	MinStepFraction = 0.6,
	ReachStuds = 7,
	ReachSlackStuds = 1.5,
	ConeDegrees = 55,
	AimToleranceDegrees = 35,
	FinisherKnockback = 70,
	FinisherKnockUp = 32,
	CameraKick = { Jab = 0.6, Cross = 0.9, Uppercut = 1.6, Shot = 0.35 },
	Shot = { PerSecond = 12, SpeedStudsPerSecond = 600, Damage = 22, MaxRangeStuds = 500,
		MaxLivePerPlayer = 24, MaxLiveTotal = 64 },
	ArmColor = Color3.fromRGB(40, 44, 52),
	KnuckleGlow = Color3.fromRGB(0, 230, 255),
}
CreatorConfig.Assets = { -- Creator Store ids; 0 = procedural / silent
	PunchSound = 0, HandShotSound = 0, DomainSound = 0, BurstSound = 0, FreezeSound = 0, DetonateSound = 0,
	ArmsMesh = 0, PunchAnimation = 0,
}

-- Equip / creatures / eyes / tests ------------------------------------------------------------
CreatorConfig.Equip = { OutOfCombatSeconds = 3, SwapCooldownSeconds = 2, AttributeThrottleSeconds = 0.25 }
CreatorConfig.Creatures = {
	Ids = { "aerie", "buoy", "brineback", "cairn" },
	Names = { aerie = "Aerie", buoy = "Buoy", brineback = "Brineback", cairn = "Cairn" },
	Max = 4,
	SpawnDistanceStuds = 14,
	WanderRadiusStuds = 10,
	WalkSpeed = 7,
	StepHz = 15,
}
CreatorConfig.Eyes = {
	PartNames = { "Glow", "Eye", "EyeL", "EyeR", "Lens", "Scanner" },
	Colors = {
		Aerie = Color3.fromRGB(255, 196, 74),
		Buoy = Color3.fromRGB(75, 255, 220),
		Brineback = Color3.fromRGB(75, 255, 220),
		Cairn = Color3.fromRGB(188, 124, 255),
		Default = Color3.fromRGB(63, 208, 224),
	},
	LightName = "EyeRestoreLight",
	LightRange = 6,
	LightBrightness = 1.6,
}
CreatorConfig.QuickTests = { DummyDistanceStuds = 16, MaxDummies = 8 }

-- Shop stats ----------------------------------------------------------------------------------
CreatorConfig.Stats = {
	TtkHealth = 100,
	Damage = 120, -- per-shot damage (all pellets) that fills the bar
	HeadMax = 2.5, -- head multiplier that fills the bar
	FireRate = 900,
	Magazine = 100,
	Reload = 4, -- seconds at an empty bar (faster fills)
	Range = 700,
	Ttk = 2, -- seconds at an empty bar (faster fills)
	SwingRate = 150,
	Reach = 10,
}

-- UI / FX / keys ------------------------------------------------------------------------------
CreatorConfig.Ui = {
	Cyan = Color3.fromRGB(0, 240, 255),
	Magenta = Color3.fromRGB(255, 40, 200),
	Crimson = Color3.fromRGB(220, 20, 50),
	Ice = Color3.fromRGB(150, 230, 255),
	Glass = Color3.fromRGB(8, 10, 16),
	GlassTransparency = 0.18,
	Text = Color3.fromRGB(235, 245, 255),
	ConsoleSize = Vector2.new(720, 420),
	ConsoleSizeCompact = Vector2.new(600, 330),
	ConsoleDisplayOrder = 40,
	PopupDisplayOrder = 46,
	LauncherSize = 44,
	HudButton = 56,
	HudButtonMin = 44,
	HudGap = 8,
	HudColumns = 2,
	HudRightMargin = 12,
	HudClusterClearance = 300,
	HudTopClearance = 8,
	HudDisplayOrder = 7,
}
CreatorConfig.Fx = {
	MaxActiveEffects = 24,
	MaxParts = 400,
	PoolSize = 64,
	PhoneScale = 0.45,
	DomainArcs = 36,
	DomainRings = 3,
	ArcLifeSeconds = 0.35,
	TracerLifeSeconds = 0.12,
}
CreatorConfig.Keys = {
	Console = { Enum.KeyCode.Backquote },
	Ascend = { Enum.KeyCode.Space, Enum.KeyCode.ButtonA },
	Descend = { Enum.KeyCode.LeftControl, Enum.KeyCode.C, Enum.KeyCode.ButtonL2 },
	Dodge = { Enum.KeyCode.Z },
	Domain = { Enum.KeyCode.N },
	Slash = { Enum.KeyCode.K },
	Burst = { Enum.KeyCode.J },
	Goggles = { Enum.KeyCode.U },
	ZoomIn = { Enum.KeyCode.Equals },
	ZoomOut = { Enum.KeyCode.Minus },
	Freeze = { Enum.KeyCode.Five },
	Detonate = { Enum.KeyCode.Six },
	Track = { Enum.KeyCode.Seven },
	Punch = { Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR2 },
	HandShot = { Enum.UserInputType.MouseButton2, Enum.KeyCode.F },
}

return CreatorConfig
```
Keys were chosen to avoid the existing bindings: G/Q gadgets, E interact, F aim (only sunk while HandCombat), V melee, R reload, B back, H Bellvine, T/Y revive, L loadout, X dragon, Tab, 1-4.

### 6.2 CreatorCatalog entries (core)

| order | id | name | category | previewKind | toggleId | actionId | hudAbility | stat lines (built from CreatorConfig) |
|---|---|---|---|---|---|---|---|---|
| 1 | creator_fly | Flight | Movement | Fly | Fly | - | Ascend | SPEED `Fly.HorizontalSpeed` studs/s, CLIMB `Fly.VerticalSpeed` |
| 2 | creator_speed | Overdrive | Movement | Speed | SuperSpeed | SetSpeed | - | MULTIPLIER `Speed.Min`-`Speed.Max` (default `Speed.Default`) |
| 3 | creator_jump | Spring Legs | Movement | Jump | SuperJump | - | - | JUMP x`Jump.Multiplier` |
| 4 | creator_dodge | Phase Step | Movement | Dodge | Dodge | Dodge | Dodge | DASH `Dodge.DistanceStuds` studs, I-FRAMES `Dodge.IFrameSeconds` s, COOLDOWN `Cooldowns.Dodge` s |
| 5 | creator_goggles | Scan Goggles | Targeting | Goggles | Goggles | - | Goggles | ZOOM 2x / 4x / 8x, RANGE `Target.MaxRangeStuds` |
| 6 | creator_freeze | Cryo Lock | Targeting | Freeze | - | Freeze | Freeze | DURATION 8 / 12 / 15 s, MAX `Freeze.MaxSeconds` |
| 7 | creator_detonate | Overload Mark | Targeting | Detonate | - | Detonate | Detonate | CHARGE `Detonate.ChargeSeconds` s, SPLASH `SplashDamage` in `SplashRadius` |
| 8 | creator_track | Trace Tag | Targeting | Track | - | Track | Track | DURATION `Track.Seconds` s |
| 9 | creator_betrayal | Turncoat Signal | Targeting | Betrayal | Betrayal | - | - | TARGETS opposing bots |
| 10 | creator_oneshot | Null Round | Combat | OneShot | OneShot | - | - | DAMAGE `OneShot.Damage` |
| 11 | creator_hands | Iron Hands | Combat | HandCombat | HandCombat | Punch | Punch | COMBO 20 / 20 / 30 / 45, REACH `ReachStuds`, HAND SHOT `Shot.Damage` x `Shot.PerSecond`/s |
| 12 | creator_burst | Overload Burst | Combat | Burst | OverloadBurst | Burst | Burst | DAMAGE `Burst.Damage`, RADIUS `Burst.Radius`, COOLDOWN `Cooldowns.Burst` s |
| 13 | creator_domain | Severance Field | Combat | Domain | Domain | DomainCast | Domain | RADIUS `Domain.Radius`, DURATION `Domain.DurationSeconds` s, TICK `Domain.DamagePerTick` / `Domain.TickSeconds` s |
| 14 | creator_slash | Building Slash | World | Slash | BuildingSlash | Slash | Slash | RANGE `Slash.RangeStuds`, CUTS `Slash.MaxCuts`, DAMAGE `Slash.Damage` |
| 15 | creator_nocooldowns | Zero Wait | World | NoCooldowns | NoCooldowns | - | - | COOLDOWNS x`NoCooldownsScale` (melee powers 0) |
| 16 | creator_shield | Aegis Shell | World | Shield | Shielded | - | - | DAMAGE TAKEN 0 |

Descriptions are one line in plain words, for example creator_domain: "A black-glass obelisk rises and fills the area with crimson cuts. Enemies inside fall; allies are shielded." No anime names and no religious terms.

---

## 7. Integrator hunks

### 7.1 `src/shared/Net.luau`
EventName union, after the `-- [RoofGnawer]` block (`| "DragonFx"`, line ~101):
```lua
	-- [Creator] creator mode (CreatorSystem / CreatorClient / CreatorFx)
	| "CreatorToggle"
	| "CreatorAction"
	| "CreatorFx"
```
EVENTS list, after `"DragonFx",` (line ~152):
```lua
	-- [Creator]
	"CreatorToggle",
	"CreatorAction",
	"CreatorFx",
```
No unreliable names. Also add these three to the header doc comment (lines 1-48) with their argument lists from 2.1.

### 7.2 `src/server/init.server.luau` (after line 31, the RoofGnawer insert; before `table.insert(ORDER, "PortWildlifeSystem")`)
```lua
-- [Creator] Permissions is dependency-free: before OwnerPerks (and so before SessionSystem / DevCommands).
table.insert(ORDER, table.find(ORDER, "OwnerPerks") or #ORDER + 1, "Permissions")
-- [Creator] CreatorSystem: after Weapon/Status/Bot/Loadout/Reward/Match systems, before DevCommands.
table.insert(ORDER, table.find(ORDER, "DevCommands") or #ORDER + 1, "CreatorSystem")
```

### 7.3 `src/client/init.client.luau` (after line 41, the RoofGnawerController insert)
```lua
-- [Creator] creator mode: fly/HUD/console, goggles, hand combat, creator FX, shop overlay.
table.insert(ORDER, "CreatorController")
table.insert(ORDER, "GogglesController")
table.insert(ORDER, "HandCombatController")
table.insert(ORDER, "CreatorFx")
table.insert(ORDER, "ShopExtras")
```
The client loader uses `Controllers:WaitForChild(name)`, which waits forever for a missing module. Insert a line only when its controller file is merged.

### 7.4 `src/shared/Config.luau` (~616) and `src/server/Systems/OwnerPerks.luau` (31)
```lua
	GrantKinds = { "Weapon", "Primary", "Secondary", "Melee", "Gadget" },
```
In OwnerPerks line 31, use the same default list: `else { "Weapon", "Primary", "Secondary", "Melee", "Gadget" }`.

Why: `Progression.ShopItem.kind` is `"Weapon"` for guns. `"Primary"` and `"Secondary"` are slots, so before this fix no gun was ever granted.

### 7.5 `src/shared/PortFauna.luau` (template path, before line 18 `if copy.PrimaryPart then return copy end`)
```lua
		local util = (script.Parent :: any):FindFirstChild("Util")
		local eyes = if util then util:FindFirstChild("EyeRestore") else nil
		if eyes and eyes:IsA("ModuleScript") then
			(require(eyes) :: any).apply(copy, nil, id)
		end
```
This only runs on the template branch, which Lune smoke tests never reach (they pass `nil`).

### 7.6 Merge order
Merge in this order: core, then targeting, then movement, then domain, then hands, then equip, then shop, then console, then integrator.
- Before the merge, CreatorSystem tolerates missing handlers.
- After the merge, run:
  - `syntax-check.luau` over every new and changed file;
  - `creator-smoke.luau`;
  - `wildlife-smoke.luau` and `hq-smoke.luau`, to show there is no regression.

---

## 8. Test plan

### 8.1 Lune smoke test: `tools/blackline/creator-smoke.luau` (integrator, A2)

Run from the repo root: `C:/Users/darkr/Tools/roblox_bin/lune-0.11.2/lune.exe run tools/blackline/creator-smoke.luau`. Use the loader pattern from `hq-smoke.luau`: `run(file, env)` with `@lune/roblox` globals, a `script` table shim and `require = function(m) return m end`.

1. **CreatorConfig**:
   - Loads.
   - `ToggleIds` has 13 unique entries and `ActionIds` has 20 unique entries.
   - Every `ActionRequires` key is an action and every value is a toggle.
   - Every action has a `Cooldowns` entry.
   - `Freeze.Choices == {8, 12, 15}` and `Freeze.MaxSeconds == 15`.
   - `Speed.Min == 1` and `Speed.Max == 4`.
   - `HandCombat.Combo` damages are `20, 20, 30, 45`.
   - `Domain.Radius == 40`, `DurationSeconds == 6`, `TickSeconds == 0.25`.
   - `Creatures.Max == 4`.
   - `Equip.OutOfCombatSeconds == 3` and `SwapCooldownSeconds == 2`.
2. **CreatorCatalog**:
   - Ids are unique.
   - Every `toggleId` is in `ToggleIds`.
   - Every `actionId` is in `ActionIds`.
   - Each of the 13 toggles has exactly one entry with that `toggleId`.
   - Stat values are non-empty strings.
3. **Gate**, loaded with an empty environment to prove it is dependency-free:
   - `rewardsBlocked` is false by default.
   - `setMatchTest(true)` blocks a fake player.
   - `resetMatch()` unblocks.
   - `blockUser` survives `resetMatch`.
   - `isCreatorKill` covers: a marked fake player (non-sticky, cleared by `resetMatch`; sticky survives); a fake model whose `GetAttribute("CreatorSpawned")` is true; not a model with only `Betrayed` (see `isBetrayedTeamKill`); `nil`; a string. It never errors.
4. **PlaneSplit**. For 200 random boxes (random rotations, sizes 1..40) and random planes through the box:
   - When `split` is non-nil, `volume(a) + volume(b) ≈ volume(original)` (1e-6 relative).
   - Both pieces keep the original rotation (`a.cframe.Rotation:FuzzyEq(cf.Rotation)`).
   - Pieces lie on opposite sides of the plane along the snapped axis.
   - The union of the two pieces' extents equals the original along the axis.
   - A plane outside or too near a face returns nil.
   - `upperIndex` picks the higher centre.
   - `tilt` is 0 for an axis-aligned normal and about 45 degrees for a diagonal one.
   - `slideDirection` is unit length and points downward (Y <= 0) when tilted.
5. **ItemStats**, loading Config, Registry, Powers (with the `FindFirstChild` shim), Gadgets (with a `RigBuilder = {}` shim), PortWildlife, CreatorConfig and CreatorCatalog:
   - `forId("ar47_vandal")`: MAGAZINE equals `Config.Ammo.MagazineSize` (64), FIRE RATE is `"600 RPM"`, and TTK shots equal `ceil(100 / 21) = 5`.
   - Every Registry id gives non-nil Stats with a weapon or melee kind.
   - Every `Gadgets.ids()` id gives Stats.
   - `forId("pet_Cairn")` HEALTH is `"135"`.
   - Every CreatorCatalog id gives Stats.
   - An unknown id gives nil.
   - Every `bar` is in [0, 1].
6. **EyeRestore**:
   - Build an `@lune/roblox` `Instance.new("Model")` holding Parts named `EyeL` and `Body`.
   - `apply` returns 1, `EyeL.Material == Neon` and exactly one PointLight exists.
   - A second `apply` adds no second light.
7. **Syntax**: run `syntax-check.luau` over every new and changed file.

Print `"creator-smoke: N checks passed"`. Exit non-zero on the first failure.

### 8.2 Studio checklist (two clients + phone emulator)

The main session runs this. Use Test > Clients and Servers with 2 players, plus Device Emulator "iPhone 14 landscape" on client 2. Offensive powers hurt players and bots only during live combat (`/cwsolo` or `/cwduo`). Dummies are always damageable.

| # | Step | Expect |
|---|---|---|
| 1 | Join in Studio | both clients have `CreatorAuthorized=true`, because Studio authorizes everyone; the CREATOR launcher is top-right under the top bar |
| 2 | Client 1 presses Backquote | the console opens; tabs POWERS / COMBAT / TARGET / WORLD / TESTS; compact layout on the phone client |
| 3 | Client 1 master ON, ENABLE ALL | every `Creator_*` true; HUD bar on the right above the cluster; no overlap with the joystick, cluster or top bar at 667x375 and 844x390 |
| 4 | `/cwsolo`, then fight | the first toggle on in a running match gives "TEST SESSION - NO REWARDS" on BOTH clients and `Creator_TestSession=true` on everyone |
| 5 | Results screen | both players get 0 Credits and 0 XP; Contracts, Achievements, Mastery and Season are unchanged (compare the profile before and after) |
| 6 | Next match with every toggle off | no test notice; rewards pay normally |
| 7 | Fly | Space/A ascend, Ctrl/C/L2 descend, camera-relative; phone ASCEND/DESCEND; stops on death and toggle off; no leftover constraints after respawn |
| 8 | Speed slider x1-x4, carry the Core | moves faster; the Core is NOT sent home (creator exemption) |
| 9 | SuperJump, then respawn | jump is higher and stays higher after respawn |
| 10 | Dodge into enemy fire | dash plus afterimage; no damage taken during the 0.3 s window |
| 11 | Goggles 2x/4x/8x | zoom wins over ADS; the overlay shows name, team, HP, distance and status; locks the bot nearest the crosshair only with LOS |
| 12 | FREEZE 8 / 12 / 15 on a bot | ice shell plus countdown; the bot does not move or shoot; unfreezes on time; a frozen player client cannot fire |
| 13 | DETONATE on a bot near another bot and a teammate | 0.8 s glyph, then a burst; target and enemy splash die; the teammate is untouched; nearby props wake |
| 14 | TRACK | marker visible only on client 1 for 20 s |
| 15 | Betrayal | opposing bots shoot each other; humans are attacked only in Studio or Private |
| 16 | OneShot rifle vs a bot with a teammate alive (revive downs) | one hit kills; no down |
| 17 | Shielded; client 2 shoots client 1 | client 2 sees "Shielded"; no damage |
| 18 | DomainCast | obelisk, crimson rings and arcs, cyan dome on allies; enemies inside die; allies and caster unharmed; shake inside only; some plain block parts are cut |
| 19 | Slash at a wall and a pillar | side cut slides off, straight cut drops; sparks and glowing face; the deck, shutter, Core and spawn are never cut |
| 20 | RESTORE, then match end | every cut part is back at its original CFrame, colour and material; no debris remains |
| 21 | Burst | enemy-only damage, knockback, props wake, nothing cut |
| 22 | HandCombat | the weapon is hidden and arms show; LMB jab-jab-cross-uppercut (20/20/30/45) with finisher knockback; RMB/F hand shots at 12/s; the gun never fires; phone PUNCH and HAND SHOT work |
| 23 | Non-creator (client 2), out of combat for 3 s, Armory swap | weapon swaps live; label "EQUIP NOW"; swap back keeps the spent ammo; inside 2 s cooldown or in combat, next spawn |
| 24 | Creator EQUIP NOW from the shop row | immediate swap, even in combat |
| 25 | Shops (both clients): STATS button, IN ACTION / STATS / EQUIP NOW row | positioned as section 4.8; no overlap with Index, Mode, Wishlist, Tools or Step; guns have no IN ACTION; only one animated viewport at a time |
| 26 | Storefront CREATOR tab | visible only while CreatorMode; opens CREATOR ONLY; no prices; TOGGLE works |
| 27 | Spawn creature x4, then a 5th | 4 animated creatures with glowing eyes; the 5th is refused; ClearCreatures, DISABLE ALL and match reset remove them |
| 28 | Quick tests | Reset respawns; Heal fills HP; Spawn Dummy (cap 8); Clear Effects unfreezes and untracks; Recharge clears melee and gadget cooldowns |
| 29 | Roof Gnawer with an imported visual | neon eyes and an EyeGlow that dims during Recovery |
| 30 | Client 2 sends forged remotes from the command bar (bad ids, NaN vectors, a far target, 100 calls per second) | dropped; audit lines; no errors; no effect |
| 31 | Public-session dry run: temporarily force `sessionKind()` to return "Public" in a local edit, never committed | creator powers never hurt client 2; kills by client 1 add nothing to anyone's stats; only client 1's rewards are off; "CREATOR MODE ON - YOUR REWARDS ARE OFF" shows; the Core cannot be picked up while CreatorMode |
| 32 | Leave and rejoin as the creator | toggles reset to off; Gate keeps the sticky public block |
| 33 | Performance with Domain and 24 hand shots on the phone emulator | no frame stalls; FX part count stays at or under `Fx.MaxParts` |

---

## 9. Known risks and gaps

1. **ShopSystem text mismatch.** `ShopSystem.onEquip` appends "(from your next spawn)" whenever live combat is on. After D17 that text is wrong for live swaps. ShopSystem is a hot file and nobody owns it; it needs a follow-up edit.
2. **A1.** The HandCombat fire and ADS gates live in movement's WeaponController edit, not in hands. Hands depends on it. ContextActionService sinking alone may not stop InputController.
3. **Offensive powers need live combat.** They go through `WeaponSystem.damage`, which requires the creator to be deployed and armed, and players and bots to be in live combat. Dummies are always damageable. In HQ, powers only hit dummies.
4. **Overlay fragility.** ShopExtras depends on Storefront and Armory instance names and offsets (`Details`, `Showroom`, `Detail`, `Preview`, `ItemName` rich text, `Navigation`, `Close`). A hot-file refactor silently disables it. It is a safe no-op by design.
5. `CompanionClips` / `CompanionRig` / `CompanionController` do not exist on this branch. ActionPreview falls back to PortMotion.
6. NoCooldowns covers melee powers and creator actions only. GadgetSystem cooldowns are hot and not covered. Recharge clears them once.
7. Gate is not retroactive. Kills paid before the first toggle in a match stay paid. In Studio and Private, the match-wide test flag starts at the first toggle or action.
8. Environment prop wakes from Detonate and Burst are limited by PhysicsPropService caps. Pre-fractured walls only.
9. Studio-only differences: everyone is authorized in Studio, and `MeleeAbilitySystem.combatAllowed` is true in Studio. Behaviour in live servers (Private or Public) must be checked once in a private server before release.
10. Server-steered fly is not anti-cheat checked. Only CoreSystem is exempted. Other speed or position checks, if added later, must read `CreatorMode`.
11. Building cut restore re-parents clones, so any script holding a reference to an original part loses it. Gameplay-tagged parts are excluded for that reason.
12. `Controllers:WaitForChild` hangs if the integrator adds a controller line before its file is merged.
