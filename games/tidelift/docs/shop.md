# TIDELIFT shop design (draft)

Status: **design only.** Nothing here ships in Milestones 1–2. Bolts arrive in Milestone 3; anything
paid follows the phase gates below and the studio money playbook (`/docs/MONETIZATION.md`). Every
price, rate and limit is a starting value to be tested, not a decision.

## 1. Currencies

| Currency | How you get it | What it buys |
|---|---|---|
| **Bolts** (in-game, Milestone 3) | 20 per delivered pod to each participating player, +10 when all three pods are delivered. Kept on failed runs. A full three-pod run pays 70. | Cosmetics, helper tools |
| **Robux** | Real money | Helper tools straight away, passes, private servers |

**No bolt packs for Robux at first.** Bolts then always mean "I played", and every helper tool keeps
a real free path (edge test rule 3). Revisit only with retention data.

## 2. Helper tools (crew-wide, Edge Ladder Tier 3)

TIDELIFT is co-op, so tools help the whole crew. The buyer is the hero, and every use is announced.

| Tool | Effect | Robux | Bolts | From |
|---|---|---|---|---|
| Tide Delay | Next flood stage starts 15 s later, for everyone | 35 | 150 | M2 (needs tide) |
| Lifebuoy | For one run, anyone who falls in is back on the dock at once (normally 3 s) | 25 | 100 | M3 |
| Flare | Highlights every pod and the safe route for 20 s | 25 | 100 | M3 |
| Turbo Winch | Crane moves 25% faster for one run | 49 | 200 | M3 |
| Overtime | +30 s, once, when the clock reaches zero | 49 | 200 | M3 |

### Limits (server checks, never just hidden UI)
- At most one of each tool per run, and at most one paid tool per player per run.
- Every use is shown to the crew: a feed line ("Sam fired a Tide Delay") plus an in-world effect.
- Tools soften mistakes; they never make the decision. Not usable during the debrief.
- Free path: about 2–3 good runs earn any tool with bolts (edge test target: one per ~3 games).
- If non-payer Day 1 / Day 7 return drops after a tool ships, roll it back (playbook section 2).

### Never sold (Tier 4 or core-loop paywall)
Auto-deliver a pod, stop or skip the tide, skip a flood stage, unlock a pod or path, permanent crane
speed or stat boosts, extra required pods counted as delivered, anything a free crew needs to finish.

## 3. Cosmetics (Tier 0–1)

| Item | Price | Notes |
|---|---|---|
| Crane paint jobs | 75–99 R$, or free at 40 / 120 / 240 lifetime bolts | Shows while *you* operate, so the crew sees it |
| Hook styles | 75 R$ or bolts | Same: visible to everyone |
| Pod faces and stickers | 75 R$ or bolts | Applies to pods you deliver |
| Rescue horn | 49 R$ | Plays on your delivery |
| Ping marker styles | 49–75 R$ | Must keep the marker shape readable |
| Dock emotes | 49–75 R$ | |
| Ferry flags, titles ("Harbour Master") | 99 R$ or earned | |
| Gifting | Same price | Buy any cosmetic for a crewmate |

All cosmetics follow the Theme and art rules: no neon floors, no gradients, readable without colour.

## 4. Passes and servers (Tier 0–2)

| Product | Price | Contents |
|---|---|---|
| VIP pass | 149–199 R$ | Name tag, gold crane paint, extra ping styles, +10% bolts (bolts buy only cosmetics and tools with caps) |
| Starter pack | 99–149 R$ | Crane paint, hook style, 2 Tide Delays. Shown once in the store; no countdown. |
| Private server | 50–100 R$ / month | Friend groups and creators |

## 5. Store and offer rules
- **Harbour Store** kiosk on the safe dock, usable between runs (Dock and Debrief phases only).
- The debrief may suggest one item, once per session per item.
- No purchase prompts on join, during a run, or right after a failed run.
- No paid random items, no fake scarcity, no invite or like rewards (playbook hard no's).
- Purchases: native prompts on the client, grants on the server through idempotent `ProcessReceipt`
  (record `PurchaseId` with `UpdateAsync`, return `PurchaseGranted` only after the save). Studio uses
  test purchases and a separate data store.

## 6. When each part ships

| Phase | Gate | Add |
|---|---|---|
| M1–M2 | Loop works in playtests | Nothing paid |
| M3 | Closed playtest | Bolts, free cosmetic unlocks at 40 / 120 / 240 |
| Launch (M4) | Live and stable | Private servers, 3–5 cosmetics, starter pack |
| Early | ~100 daily players returning on their own | VIP pass, helper tools (after the edge test), gifting |
| Growth | ~1,000 daily players | Rotating shop, seasonal paint jobs |

## 7. Draft ProductCatalog

Draft data for the shared `ProductCatalog` module (playbook section 6). Doc only: no Luau module
until money is in scope. Robux prices are display values; Roblox is the source of truth.

| id | kind | tier | robux | bolts | effect | limitPerRun | crewWide | freePath |
|---|---|---|---|---|---|---|---|---|
| tool_tide_delay | product | 3 | 35 | 150 | Next flood stage +15 s | 1 per crew | yes | Bolts |
| tool_lifebuoy | product | 3 | 25 | 100 | Instant water reset this run | 1 per crew | yes | Bolts |
| tool_flare | product | 3 | 25 | 100 | Show pods and safe route 20 s | 1 per crew | yes | Bolts |
| tool_turbo_winch | product | 3 | 49 | 200 | Crane speed x1.25 this run | 1 per crew | yes | Bolts |
| tool_overtime | product | 3 | 49 | 200 | +30 s once at zero | 1 per crew | yes | Bolts |
| paint_harbour_blue | bolts | 0 | — | 40 lifetime | Crane paint | — | no | Lifetime unlock |
| paint_rust_red | bolts | 0 | — | 120 lifetime | Crane paint | — | no | Lifetime unlock |
| paint_storm_grey | bolts | 0 | — | 240 lifetime | Crane paint | — | no | Lifetime unlock |
| paint_custom_01 | product | 0 | 99 | — | Crane paint | — | no | None (cosmetic) |
| hook_style_01 | product | 0 | 75 | 300 | Hook style | — | no | Bolts |
| horn_rescue_01 | product | 0 | 49 | — | Delivery horn | — | no | None (cosmetic) |
| ping_style_01 | product | 1 | 49 | 200 | Ping marker style | — | no | Bolts |
| title_harbour_master | bolts | 0 | — | 500 lifetime | Debrief title | — | no | Lifetime unlock |
| pass_vip | pass | 0 | 149 | — | Tag, gold paint, ping styles, +10% bolts | — | no | None (cosmetic) |
| pack_starter | product | 0 | 99 | — | Paint, hook, 2 Tide Delays | once per account | no | Parts earnable |
| server_private | private server | 2 | 50 | — | Private server, monthly | — | no | Public servers |

Per-run limits mean "per crew per run" for crew-wide tools; one paid tool per player per run on top.
