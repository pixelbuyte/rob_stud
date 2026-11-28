# 08 - Roblox platform services, policy and tooling (research, checked 2026-11-28)

Scope: BLACKLINE directive sections FULL 14-20, 22, 25, 26, 27 (cited as `D:line`, file `blackline_directive.md`). This is web research only. I did not read the project code, so "DONE" here means "the platform already provides it". Every claim links to a page I opened on 2026-11-28. Docs pages show no "last updated" date (footer only says (c)2026), so treat the numbers as current on that date.

## 1. Classification of brief requirements against the platform

| Brief requirement | Status | Evidence / note |
|---|---|---|
| Versioned profile, session handling, retries, autosave, migrations, shutdown (D:669-698) | PARTIAL (platform gives primitives; you build or vendor the rest) | DataStoreService has no built-in session lock. [ProfileStore](https://madstudioroblox.github.io/ProfileStore/) adds one. Migrations are yours to write. |
| "Do not silently overwrite on load failure" (D:695) | PARTIAL | `StartSessionAsync` "may return nil" ([API](https://madstudioroblox.github.io/ProfileStore/api/)). Kick the player or put them in read-only mode. Never fall back to the template. |
| Developer Product receipts with persistent idempotency (D:564-566) | PARTIAL | Roblox's own sample keys `UpdateAsync` on `PurchaseId` and says it "does not completely mitigate cross-server" failures ([MarketplaceService](https://create.roblox.com/docs/reference/engine/classes/MarketplaceService)). |
| "Never hardcode imaginary product IDs" plus a registry (D:568-570) | DONE as policy | Only the owner can create products, in Creator Hub > Monetization ([dev products](https://create.roblox.com/docs/production/monetization/developer-products)). |
| Cart that checks out in Robux (D:1734-1754) | CONFLICT (the brief already concedes it at D:1754) | `PromptBulkPurchase` exists, but its documented samples use only `AvatarAsset`/`AvatarBundle` line items. No multi-item purchase API for developer products was found. A Robux "cart" has to run one `PromptProductPurchase` per item, or sell a pre-made bundle product. |
| No paid randomized rewards (D:542) | DONE as policy | Avoiding paid random items removes the need for odds disclosure and `ArePaidRandomItemsRestricted` gating ([paid random items](https://create.roblox.com/docs/production/monetization/paid-random-items)). |
| No pay-to-win (D:572) | Not platform-mandated | No pay-to-win rule found on the [monetization overview](https://create.roblox.com/docs/production/monetization) or the [subscriptions](https://create.roblox.com/docs/production/monetization/subscriptions) page. It is the owner's own rule, which is fine. |
| Age-related restrictions (D:574) | PARTIAL | `PolicyService:GetPolicyInfoForPlayerAsync` returns 11 keys, including `ArePaidRandomItemsRestricted`, `IsEligibleToPurchaseSubscription`, `IsEligibleToPurchaseCommerceProduct` and `IsPaidItemTradingAllowed` ([PolicyService](https://create.roblox.com/docs/reference/engine/classes/PolicyService.md)). |
| Optional supporter benefits / premium track (D:557, D:631) | PARTIAL | Subscriptions: Robux price of at least 49, at most 50 per game, benefits must last the full term, no mutually exclusive tiers ([subscriptions](https://create.roblox.com/docs/production/monetization/subscriptions)). |
| Friend invites, joining friends (D:606-610) | DONE (platform) | `SocialService:CanSendGameInviteAsync` / `PromptGameInvite`, `Player:GetFriendsOnlineAsync` (default cap 200) ([SocialService](https://create.roblox.com/docs/reference/engine/classes/SocialService), [Player](https://create.roblox.com/docs/reference/engine/classes/Player)). |
| Parties, same-server first (D:607-620) | PARTIAL | Platform parties exist: `Player.PartyId` and `SocialService:GetPlayersByPartyId` / `GetPartyAsync`. A party *leader UI* is custom work. |
| Shared/cross-server matchmaking (D:612) | PARTIAL | [Matchmaking](https://create.roblox.com/docs/matchmaking) scores public servers by weighted signals. Lobby to match flow needs `TeleportAsync` + `ReservedServerId` ([teleport](https://create.roblox.com/docs/projects/teleport)) and MemoryStore queues ([limits](https://create.roblox.com/docs/cloud-services/memory-stores)). |
| Player reporting, mute (D:614-615) | PARTIAL | TextChatService applies "privacy settings, age-based limits, text filtering, and abuse reporting automatically", and custom chat must go through it ([chat guidelines](https://create.roblox.com/docs/chat/guidelines)). `/mute` is built in. No documented in-experience "report player" prompt API was found (searched docs for ReportAbuse / report prompt), so do not build a custom report form that bypasses the Roblox menu. |
| Ranked / leaderboards (D:624-642) | MISSING (custom) | Build on OrderedDataStore (GetSortedAsync budget is `5 + numPlayers x 2`/min, [limits](https://create.roblox.com/docs/cloud-services/data-stores/error-codes-and-limits)). |
| Controller sensitivity, key rebinding, mobile HUD (D:799, D:809) | PARTIAL | The Input Action System is fully released (see section 5). A player-facing rebinding API is not documented. Rebinding by rewriting `InputBinding.KeyCode` at runtime is unverified. |
| Analytics events (D:815-838) | DONE (platform) with limits | See section 6. |
| Tools list (D:840-861) | PARTIAL | TestEZ is archived. The Blender MCP repo has been renamed. See section 7. |

## 2. DataStoreService and profiles

- **Budgets per server/min:** Get, Set, Increment and Remove are each `60 + players x 40`. `UpdateAsync` consumes both the read and the write budget. ListKeys and GetSorted are `5 + players x 2`. Experience-wide: read `300 + CCU x 40`, write `300 + CCU x 20`.
- **Size and throughput:** 4,194,304 chars per value. Per key, 25 MB/min read and 4 MB/min write. Storage is capped at `500 MB + 1 MB x lifetime users`. Studio has separate, possibly lower limits ([limits](https://create.roblox.com/docs/cloud-services/data-stores/error-codes-and-limits)).
- **Practices:** Prefer `UpdateAsync` when a write depends on the current value. Cache data per session and save periodically, on leave, on shutdown, and at purchase checkpoints. Retry with capped exponential backoff plus jitter, in order per key. Treat failed writes as possibly committed ([best practices](https://create.roblox.com/docs/cloud-services/data-stores/best-practices)). `UpdateAsync` callbacks may not yield, and returning nil cancels the write ([overview](https://create.roblox.com/docs/cloud-services/data-stores)).
- **BindToClose:** The [DataModel page](https://create.roblox.com/docs/reference/engine/classes/DataModel) does not state a time limit. The commonly cited 30 s limit is **unverified**. Its sample skips saving in Studio.
- **Studio access:** Off by default. Docs say "do not enable this setting for live games" and to use a separate test version instead ([overview](https://create.roblox.com/docs/cloud-services/data-stores)).
- **ProfileStore:**
  - Status and licence: successor to ProfileService, Apache-2.0, `wally.toml` version 1.0.3, last commit 2025-07-31 (SHA `45c9847`), not archived ([repo](https://github.com/MadStudioRoblox/ProfileStore)). Default autosave is 300 s (was 30 s), and profiles are backward-compatible with ProfileService.
  - Shutdown is handled internally: `ProfileStore.IsClosing` and `OnLastSave("Shutdown")`.
  - `Profile:Save()` is meant for critical moments such as purchases.
  - `ProfileStore.Mock` gives a throwaway store for Studio.
  - **Vendoring without Wally:** the whole library is one file, `ProfileStore.luau`, at the repo root. Copy it plus `LICENSE` into a Rojo-owned folder (for example `src/server/Vendor/ProfileStore.luau`) and record the commit SHA in a header comment.
- **Schema migration (pattern, not a platform API):** Store `SchemaVersion` in `Profile.Data`. Run an ordered chain of migration functions `v(n) -> v(n+1)` right after the session starts, then call `Reconcile()`. Refuse to load data whose version is newer than the code knows.

## 3. MarketplaceService, monetization and policy

- **ProcessReceipt contract:** Only one server script may set it. Return `PurchaseGranted` only after the grant is persisted. Otherwise return `NotProcessedYet`, and the receipt is retried when the player rejoins. Do not grant from `PromptProductPurchaseFinished` ([dev products](https://create.roblox.com/docs/production/monetization/developer-products)).
- **BindReceiptHandler:** `MarketplaceService:BindReceiptHandler(Enum.ReceiptType, handler, filter?)` now appears on the class page with `DeveloperProduct` and Robux-transfer samples. The page gives no description or status, so treat it as **unverified/new** and stay on `ProcessReceipt` until it is documented.
- **Recommended flow:** Inside the player's ProfileStore session, check a `PurchaseHistory[PurchaseId]` set. If the ID is absent, apply the grant, add the ID, call `Profile:Save()`, then return `PurchaseGranted`. Roblox does not keep per-user purchase history for you.
- **Product types:**

  | Type | Use |
  |---|---|
  | Developer products | Repeatable purchases, 1 to 1,000,000,000 Robux. |
  | Passes | One-time, permanent. Passes can now have **free trials**: use `GetPassOwnershipAsync().Owned` for permanent rewards, because `UserOwnsGamePassAsync` is true during a trial ([passes](https://create.roblox.com/docs/production/monetization/passes)). |
  | Subscriptions | Recurring benefits; status is checked on the server with `GetUserSubscriptionStatusAsync`. |

- **Cross-game dev-product sales** "end May 30, 2026" ([dev products](https://create.roblox.com/docs/production/monetization/developer-products)).
- **Required disclosures:** Discounts must be genuine, and countdown timers must not be fake or auto-restart. Avoid pushy messaging to minors ([monetization](https://create.roblox.com/docs/production/monetization)). Paid random items need numeric odds that sum to 100% and PolicyService gating. In Brazil, under-18s cannot access them ([paid random items](https://create.roblox.com/docs/production/monetization/paid-random-items)).

## 4. Content maturity and real-world names

- **Labels:** [Content maturity](https://create.roblox.com/docs/production/promotion/content-maturity.md) defines:
  - Mild violence: "implied or unrealistic ... bodies disappearing the moment their health reaches zero".
  - Moderate violence: "non-graphic, realistic-looking depictions of violence".
  - Mapping: Mild = "repeated mild violence"; Moderate = "moderate violence, light realistic blood"; Restricted = strong violence (18+ ID-verified).
- **Where BLACKLINE lands (my inference, not stated by Roblox):** A PvP shooter with realistic-looking guns, humanoid targets and repeated violence will most likely rate **Moderate** (Select 9-15 plus 16+). It could rate **Mild** only if the presentation stays unrealistic, for example ragdoll-free despawns and stylized hits. Without a completed questionnaire, Roblox "restricts the playability".
- **Disallowed:** "Realistic or real-world depictions of extreme gore, graphic violence, or death", and real-world weapon-making instructions ([Community Standards](https://about.roblox.com/community-standards)). The Standards list "Realistic modern firearms outside of in-game items" as restricted, so in-game items are allowed.
- **Names:** Roblox removes content on valid trademark takedowns and may act proactively ([IP guidelines](https://create.roblox.com/docs/production/publishing/ip-guidelines)). The brief's fictional names (for example D:308 "M45 Enforcer") are the right approach. Avoid real manufacturer names, model names and logos.

## 5. Input

- **IAS (`InputContext` / `InputAction` / `InputBinding`):** "now fully released", posted 2026-06-11 ([DevForum](https://devforum.roblox.com/t/full-release-input-action-system-ias-newly-converted-player-scripts/4678416)).
  - Default PlayerScripts migrate via `Workspace.PlayerScriptsUseInputActionSystem`.
  - Phase 2 (ETA early 2027) makes it the default and "will likely break games that depend on the old scripts".
  - Phase 3 (ETA mid 2027) removes the old scripts.
  - The Input Action Manager editor was fully released on 2026-10-29 ([DevForum](https://devforum.roblox.com/t/full-release-input-action-manager/4965021/1)).
  - Touch is bound through `InputBinding.UIButton` ([IAS docs](https://create.roblox.com/docs/input/input-action-system)).
- **ContextActionService:** not marked deprecated; only `BindActionToInputTypes` carries a Deprecated tag ([CAS](https://create.roblox.com/docs/reference/engine/classes/ContextActionService)).
- **Gamepad:** The [gamepad docs](https://create.roblox.com/docs/input/gamepad) present IAS as the cross-platform approach and suggest R2 to fire, L2 to aim, and the Controller Emulator for testing.
- **Preferred input:** `UserInputService.PreferredInput` (Touch / Gamepad / KeyboardAndMouse) with a property-changed signal ([UIS](https://create.roblox.com/docs/reference/engine/classes/UserInputService)).
- **GUI navigation:** `GuiService.SelectedObject` and `GuiNavigationEnabled`. The selection-group methods are deprecated ([GuiService](https://create.roblox.com/docs/reference/engine/classes/GuiService)).

## 6. Social and AnalyticsService

- **Teleport:** `TeleportAsync` is server-only. Reserved servers are addressed with `TeleportOptions.ReservedServerId` (a GUID). Retry on failure and handle `TeleportInitFailed`. Teleport data is client-visible, so it must not be trusted. Set place access to "Secure within universe" ([teleport](https://create.roblox.com/docs/projects/teleport)).
- **MemoryStore:**
  - Request units: `1000 + 120 x CCU`/min.
  - Memory: `64 KB + 1.2 KB x users`.
  - Items: 32 KB max value, default expiry 45 days.
  - Partitions: a queue lives on one partition, which throttles at about 30k units/min, so shard if needed ([memory stores](https://create.roblox.com/docs/cloud-services/memory-stores)).
- **Age checks:** required for chat globally since January 2026 ([Roblox newsroom](https://about.roblox.com/newsroom/2026/01/roblox-age-checks-required-to-chat)). Expect less chat, so design party and voting flows that work without chat.
- **AnalyticsService:** `LogEconomyEvent`, `LogFunnelStepEvent`, `LogOnboardingFunnelStepEvent`, `LogProgressionEvent`, `LogCustomEvent` and `LogJourneyEvent`. The `Fire*` methods are deprecated ([API](https://create.roblox.com/docs/reference/engine/classes/AnalyticsService)).
- **Analytics limits:**
  - Rate: `120 + 20 x CCU` requests/min for all event types.
  - Custom fields: 3, and values group as "Other" after 8,000.
  - Economy: 10 resource types; transaction types group as "Other" after 20, SKUs after 100.
  - Funnels: 10 funnels, 100 steps each.
  - Custom events: 100 names.
  - Server-only, published games only, with up to 24 h delay ([limits](https://create.roblox.com/docs/production/analytics/event-types), [custom events](https://create.roblox.com/docs/production/analytics/custom-events)).

## 7. Tooling (GitHub API, 2026-11-28)

| Tool | Latest | Notes |
|---|---|---|
| Rojo | **v7.7.1** (2026-10-02), MPL-2.0 | Project pins 7.4.4. 7.5 changed the `Content` type; 7.7.0 added `rojo syncback` and websocket transport ([releases](https://github.com/rojo-rbx/rojo/releases)). The Studio plugin must be upgraded with the CLI. |
| Rokit | v1.2.0 (2025-09-30), MIT | `rokit add` / `rokit install`. Reads aftman/foreman manifests ([repo](https://github.com/rojo-rbx/rokit)). |
| Wally | v0.3.2 (2023-06-05) | Repo still gets commits (2026-10-12). Not needed if dependencies are vendored. |
| StyLua | v2.6.0 (2026-10-10) | |
| Selene | 0.32.0 (2026-10-01) | |
| TestEZ | v0.4.2, **archived** | Replace with Jest-Lua: [Roblox/jest-roblox](https://github.com/Roblox/jest-roblox), tag v3.8.0, MIT, pushed 2026-11-10. |
| Lune | v0.11.1 (2026-10-21) | Standalone Luau runtime for scripts and CI. |
| Studio MCP | built into Studio | Enable in Assistant > Manage MCP Servers ([docs](https://create.roblox.com/docs/studio/mcp)). The old `Roblox/studio-rust-mcp-server` was archived 2026-04-03. |
| Script Sync | built into Studio | Syncs Script/LocalScript/ModuleScript/Folder only. Docs say Rojo is better when the file system is the source of truth ([docs](https://create.roblox.com/docs/scripting/sync)). Do not point it at Rojo-owned folders. |
| Blender MCP (ahujasid) | PyPI `mcp-for-blender` 2.3.3 | Repo renamed to `ahujasid/mcp-for-blender`, MIT, very active (pushed 2026-11-26). `execute_blender_code` runs arbitrary Python ("ALWAYS save your work"). An anonymous usage record is collected by default, disabled with `DISABLE_TELEMETRY=true`. Its installer pipes a remote script into the shell; prefer the manual `uvx` install. Note: the Blender MCP connected to this session exposes different tool names, so confirm which server is installed. |

## 8. Animation

- **Loading:** Use `Animator:LoadAnimation`. A non-Humanoid rig such as a viewmodel needs an `AnimationController` with a child `Animator` ([using animations](https://create.roblox.com/docs/animation/using)). A client-only viewmodel parented to the camera is common community practice; no official viewmodel guide was found (**unverified as official guidance**).
- **Ownership:** Animations have their own privacy defaults ([asset privacy](https://create.roblox.com/docs/projects/assets/privacy)). Since 2025-08-21, animations can be shared with groups and granted to experiences from Creator Hub > Permissions ([DevForum](https://devforum.roblox.com/t/sharing-animation-assets-with-connections-and-groups/3892540)). The safe default is still to upload under the account or group that owns the experience.
- **Blender:** Roblox docs describe importing FBX animation in the Animation Editor onto a matching rig ([emotes import](https://create.roblox.com/docs/avatar/emotes/import), [Importer](https://create.roblox.com/docs/studio/importer)). Community threads report axis, scale and extra-track problems.

## 9. Keep / refactor / build (platform layer)

| Item | Size |
|---|---|
| Keep: Rojo-owned container layout and the server-authoritative split. | - |
| Upgrade Rojo to 7.7.1 via `rokit.toml`, and pin StyLua, Selene and Lune. | S |
| Vendor ProfileStore; build `PlayerData` with schema v1, migrations, Mock in Studio, and kick on failed load. | M |
| `Ledger`/`Transaction` service for currencies with an idempotency set. | M |
| `ProcessReceipt` router plus a `Monetization` registry (empty IDs until the owner creates products). | M |
| `Policy` module (cached per player) gating shop and trading. | S |
| `Analytics` wrapper that respects the event budgets. | S |
| IAS input layer with contexts for Play/Menu/Spectate, touch UIButtons, and gamepad UI navigation, before Phase 2 lands in early 2027. | L |
| Same-server parties and invites UI. | M |
| Reserved-server lobby/match flow with MemoryStore queues; defer until population allows. | XL |
| Viewmodel rig and animation pipeline. | L |
| Replace TestEZ plans with Jest-Lua run under Studio. | M |

## 10. Decisions that need the account owner

1. Create developer products, passes and subscriptions, and paste the real IDs into the registry.
2. Upload animations and audio under the experience owner, or grant permissions to the experience.
3. Enable Studio access to API services on a **separate test experience only**.
4. Complete the Maturity & Compliance questionnaire.
5. Set place access to "Secure within universe", enable the IAS PlayerScripts opt-in, and decide the publish timing.
6. Approve new third-party tools (Rokit, Jest-Lua) and decide the Blender MCP telemetry setting.
