# Revive tokens and the HQ cart

Owner spec package: `BLACKLINE_Revive_and_Shop` (CLAUDE.md, STORE_CONFIG.json, CHECKOUT_QA.md,
REVIVE_AND_CART_V2.png). This page covers what was built, the steps only the owner can do, and the QA
cases. Built from code only: nothing was tested in Studio yet, and no Robux was spent.

## What players get

- **Free respawn is unchanged.** A downed player can still be revived by a teammate or bleed out. A
  dead player still respawns after `Config.Match.RespawnSeconds` (5 s).
- **Revive token** (optional, stored): brings you back at **full health**. It uses your death spot if
  that spot is safe, otherwise your team spawn. You can use **one per match**, in eligible modes only.
  Tokens never expire.
- **Buying** happens only in HQ: **Armory > DAILY > REVIVES**. You can pay 75 CR for 1 token, 5 R$
  (target) for 1 token, or 12 R$ (target) for 3 tokens. The downed and death panels never sell anything.

## Files

| File | Role |
|---|---|
| `src/shared/ReviveShop.luau` | Config: products, product ids, Credits price, `PriceVersion`, eligible modes, the per-match allowance, placement rules, keys |
| `src/server/Systems/ReviveTokenSystem.luau` | Credits purchase (`ReviveBuy`), death tickets, token use (`ReviveToken`), placement, reservation and commit |
| `src/server/Systems/PurchaseSystem.luau` | The game's only `ProcessReceipt`. It now also grants `revive_1` / `revive_3`, plus a Studio-only `devReceipt` test stub |
| `src/server/Systems/DataService.luau` | Profile fields `reviveTokens` and `reviveOps` (added without a version bump; older profiles load with 0) |
| `src/server/Systems/ReviveSystem.luau` | `standUp` / `bleedOut` helpers. The existing down and revive rules are unchanged |
| `src/client/Controllers/ReviveTokenController.luau` | Downed and death panel: USE 1 TOKEN and FREE RESPAWN |
| `src/client/Screens/Armory/RevivePanel.luau` | HQ / CART modal (left half of REVIVE_AND_CART_V2.png) |
| `src/client/Screens/Armory/DailyPanel.luau` | New REVIVES button in the DAILY tab's bottom row |
| `src/shared/Net.luau` | Remotes `ReviveBuy` and `ReviveToken` |
| `src/server/Systems/DevCommands.luau` | `/cwrevive` (Studio only) |

## Eligible modes (decision)

The spec says co-op only and that ranked keeps its normal rules. The game has no co-op or ranked mode
today. The two modes that exist are both casual:

- `Core` (Floodline)
- `TDM` (every other arena)

So `ReviveShop.EligibleModes = { "Core", "TDM" }`. Any future ranked, competitive or timed mode stays
out of this list, which hides token use there and keeps the normal flow. To turn token use off
everywhere, set `ReviveShop.UseEnabled = false`. Buying still works when use is off.

Because these are PvP modes, a revive at the death spot is refused if a living enemy is within
`EnemyRadius` (10 studs). The player is then placed at the team spawn instead.

## Owner steps (Creator Hub)

The Robux buttons read **COMING SOON** and cannot be pressed until you do this:

1. Open **Creator Hub > Creations > BLACKLINE > Monetization > Developer Products**.
2. Create **Revive Token** at 5 Robux and **3 Revive Tokens** at 12 Robux. These are the spec's target
   prices: confirm them yourself. Give each one a description and an icon.
3. Copy each product id into `src/shared/ReviveShop.luau`:
   - `ReviveShop.Products.revive_1.productId`
   - `ReviveShop.Products.revive_3.productId`
4. If you change a price, set `displayRobux` to match. The shop shows the live price from
   MarketplaceService once it loads; `displayRobux` only covers the moment before that.
5. If you ever change the Credits price (`revive_1.creditPrice`), bump `ReviveShop.PriceVersion`.
   Open shops then ask players to review the new price before they confirm.
6. Publish. Test the real flow in a Studio test session first: Studio purchase prompts don't charge
   Robux. Never use live Robux transactions as automated tests.

Already known before going live (from PurchaseSystem's header): DataService has no cross-server session
lock. A player who changes servers within seconds of a purchase could briefly read an older profile.
Receipts still can't be granted twice, because the receipt id is stored in the profile.

## How it works (server rules)

**Credits:** `ReviveBuy(opId, sku, shownPrice, priceVersion)` does the following:

- Applies a rate limit and checks the operation id format.
- Checks that the SKU is sold for Credits.
- Checks that the profile is loaded and is not volatile.
- If the same `opId` was already processed, it answers "already completed" and charges nothing.
- If the price or `PriceVersion` is stale, it answers `RevivePriceChanged` and nothing changes.
- If the player has too few Credits, it answers `ReviveBuyError` and nothing changes.
- Otherwise one profile update debits 75 CR, adds 1 token and records the `opId`. The last 30 ids are
  kept.

**Robux:** the receipt id is the idempotency key. The receipt and the tokens are written in one
profile update. `PurchaseGranted` is returned only after `DataService.saveNow` succeeds; otherwise the
handler returns `NotProcessedYet` and Roblox retries. A receipt that was already stored is never
granted again. If the player is missing or their profile is not loaded, the handler also returns
`NotProcessedYet`. `ReviveGranted` reaches the client only after the save. Closing the prompt is never
treated as a grant.

**Use:**

1. Each down and each death of a deployed player creates a **death ticket**. Its id, kind (Downed or
   Dead), time and offer flag are published as player attributes.
2. `ReviveToken("Use", ticket)` checks all of the following:
   - the ticket matches, is not locked, and belongs to this match (`MatchIndex`);
   - the player is deployed on a team, the mode is eligible, and combat is live;
   - one use is still allowed this match;
   - the player has a stored token, and the profile is loaded and not volatile;
   - the character state: downed and alive, or dead and not yet respawned, with 0.6 s to spare before
     the free respawn.
3. The ticket is then **locked**, so a second click or request is refused, and the token is
   **reserved**:
   - **Downed:** the player stands up where they are if the spot is safe, otherwise at a team spawn
     point. If there is no spawn point, the request is refused before anything changes.
   - **Dead:** `LoadCharacter`, then the death spot if it is still safe, otherwise the normal team
     spawn.

   A spot is safe when there is floor within 8 studs below it, the floor is not water and is flatter
   than about 45 degrees, a 3x5x3 box above it is free of collidable parts, and no living enemy is
   within 10 studs. A down or death with no attacker (the environment: lava, fire, drowning) always
   uses a team spawn, because lava parts are not queryable and the floor check cannot see them.
   Health is set to MaxHealth.
4. The token is **committed** (`reviveTokens - 1`, one use counted) only after the new life is
   confirmed: it is still the player's character and it is alive.
5. If anything fails, the reservation is rolled back. The token stays, the player sees "Your token is
   safe", and the normal respawn happens.
6. If the match ends (or a new one starts) while a dead player's character is loading, no token is
   spent: the match reset respawns everyone anyway.

Nothing is written to the profile before the commit, so a server crash mid-revive can neither lose nor
duplicate a token. The team's objectives, scores and clocks are not touched.

**Free respawn from the panel:** for a downed player this bleeds out immediately, the same as the
timer running out (the elimination was already credited at the down). For a dead player the button
only closes the panel; the normal respawn comes on its own.

## Client

- **Downed and death panel:** just above DownedController's "YOU'RE DOWN" panel, in the same screen
  space (IgnoreGuiInset); below it does not fit a 375 px tall phone. For a dead player it is
  the death panel. It shows only when the server has published an offer, at least one token is in
  stock, and the match allowance remains. Actions:
  - **USE 1 TOKEN:** the T key or D-pad left.
  - **FREE RESPAWN:** the Y key or D-pad right.

  The buttons are large enough for touch. Your token count is shown. A failure shows its reason, and
  the token is kept.
- **HQ / CART:** tap a price to add that pack to the cart. Each pack and currency is its own line.
  Each line is reviewed and checked out on its own, and the Credits and Robux subtotals are shown
  separately. A Robux line opens exactly one native prompt, and only one prompt can be open at a time.
  Line states:
  - **BUY > CONFIRM** (Credits only)
  - **WAITING**
  - **CANCELED** (the line stays)
  - **PAID / DELIVERING**
  - **GRANTED** (the line leaves the cart)
  - **FAILED / RETRY**
  - **REVIEW** after a price change
  - **DELIVERY DELAYED** after 45 s. The checkout button is disabled because Roblox retries the
    receipt, so the player is never asked to pay again.

  REFRESH PRICES reloads the live Robux prices. A line whose price changed asks for REVIEW. Closing
  the window keeps the cart. Balances show Credits and tokens only; Roblox shows the Robux balance in
  its own window.

## Studio commands (no Robux)

- `/cwrevive`: shows tokens, uses left, the current ticket and the offer flag.
- `/cwrevive tokens <n>`: sets the stock.
- `/cwrevive receipt <revive_1|revive_3> <purchaseId>`: the **test stub**. It sends a fake receipt
  through PurchaseSystem's real handler. Repeat the same purchaseId to test a duplicate. Studio only.
  Its notice starts with "STUDIO TEST RECEIPT (no Robux)", so it never reads like a real purchase. The
  receipt is stored as `studio-test-<purchaseId>` with a negative product id. If Studio has DataStore
  API access, that entry and the tokens stay in your own profile.
- `/cwrevive uses`: resets this match's allowance.
- `/cwcr <n>`: gives Credits.

The same commands work from the server command bar:
`game.ServerStorage.CrosswireDev:Invoke("/cwrevive tokens 2")`.

## QA table (to run in Studio)

| # | Test | Setup and action | Expected |
|---|---|---|---|
| 1 | CR purchase + persistence | `/cwcr` to 150 CR, 0 tokens. Buy 1 with CR, then rejoin (Studio with API access, or a test place) | 75 CR, 1 token after rejoin |
| 2 | CR replay | Fire `ReviveBuy` twice with the same opId (double-tap CONFIRM, or a script in a test place) | 75 CR spent once, +1 token |
| 3 | Insufficient CR | 74 CR, buy a single | ReviveBuyError; still 74 CR, tokens unchanged |
| 4 | Stale price | Raise `creditPrice` / `PriceVersion` on the server only (edit while playing), then press CONFIRM | RevivePriceChanged; the line shows REVIEW; nothing charged |
| 5 | Fixed pack | `/cwrevive receipt revive_3 A` | Exactly +3 tokens, PurchaseGranted |
| 6 | Duplicate receipt | `/cwrevive receipt revive_3 A` again | +0 tokens, still PurchaseGranted |
| 7 | Robux button with id 0 | Open REVIVES | Robux prices read "SOON" and can't be pressed; the note says COMING SOON; no fake success anywhere |
| 8 | Prompt cancel (after ids are set) | Add the Robux line, BUY, then close the Roblox window | Line shows CANCELED and stays; stock unchanged |
| 9 | Prompt purchase (Studio test purchase) | BUY, then confirm in the test prompt | PAID / DELIVERING, then GRANTED (the line leaves); tokens +1 or +3 |
| 10 | Mixed cart | Add the CR line and both Robux lines | Separate CR and Robux subtotals; each line checks out on its own |
| 11 | Back | Close the cart and reopen it | Lines are kept |
| 12 | Revive at the death spot | 2 clients (or `/cwsolo`), tokens 1. Die on open floor with no enemy within 10 studs, press USE | Full health at the death spot; tokens 0; uses left 0 |
| 13 | Blocked spot fallback | Die with an enemy standing next to you (or in a tight gap), USE | Full health at the team spawn; message says team spawn |
| 14 | Downed token use | Get downed with a teammate alive, USE | Stands up at full health (here if safe, else at the spawn); the down ends |
| 15 | Free respawn while downed | Downed, press FREE RESPAWN | Bleeds out at once; the normal respawn follows; the token offer shows for the death window |
| 16 | One per match | After test 12, die again with tokens left | No USE offer; the normal respawn |
| 17 | Too late | Dead, press USE in the last 0.6 s | "Too late" error, token kept, normal respawn |
| 18 | Simultaneous clicks | Spam T and the button together (or fire `ReviveToken("Use", ticket)` twice) | One revive, one token spent |
| 19 | Spawn fails | Remove the arena's spawn points, get downed in an unsafe spot, USE | "Your token is safe"; token kept; the normal flow continues |
| 20 | Disconnect mid-revive | Leave right after pressing USE | No token spent (nothing is committed) |
| 21 | Mode gate | Temporarily set `EligibleModes = {}` | No USE offer anywhere; downed and death flow exactly as before |
| 22 | Arena not live | Die in HQ or after the match ends | No offer; open offers close when the match ends |
| 23 | Volatile profile | Simulate a failed load | Buying and using are refused, with a clear message |
| 24 | Touch HUD | Device emulator (phone) | Both panel buttons are at least 44 px; the cart fits on a 667x375 screen |
| 25 | Match ends mid-revive | Dead, press USE in the last second of the match (or `/cwend` right after USE) | "No token was spent"; stock unchanged |

Log each outcome separately (submitted, canceled, granted, spent, fallback) when you run the table.
Screenshots and real PC and mobile checkout notes still have to be made in Studio or on a device.

## Not built (out of scope here)

The spec also lists Field Patch charges, the other STORE_CONFIG offers (Crew Supply Drop, Armory Pick,
the passes), vehicles and maps. None of these were built. Revive tokens add no combat stats; the free
respawn stays the default.
