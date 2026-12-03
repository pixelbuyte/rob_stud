# BLACKLINE | Operations build brief

Extend the completed three-map BLACKLINE game with short objective jobs and long-term cosmetic unlocks. Use its existing teams, matches, drones, loadouts, shop, progression and map selection. Keep current map IDs. Tag map features in Studio and enable a mode only once its spawn, objective, extraction and return paths are tested. District 09 is the first candidate for Relay. The other two maps may be enabled as their layouts permit. Keep initial matchmaking in one queue and choose an eligible map/mode pair. A car route goes live only on a map that passes driving checks.

## What players see

Main menu → Ops Board → choose up to 3 contracts → play a 6–8 minute round → get an objective recap and credits → preview or claim a cosmetic → requeue with squad. All three tracked contracts can progress from the same match if compatible. First-clear progress is permanent and the campaign has no expiration. Let players choose a reward goal and change it without losing credits.

Example. A player picks Relay Runner and the Carbon wrap. They grab the signal flag, drop it when eliminated, and their teammate recovers it and scores. The deliverer earns the delivery, while the first carrier earns a support contribution only if the team actually scores that run. After the match, display objective contribution, mission progress and 140 credits for a first clear if earned. The wrap tracker shows the full price and balance.

## Three modes

| Mode | Rules | End condition |
|---|---|---|
| Relay | Red vs Blue. Reuse capture logic for secure points. In Flag Relay variants, take the neutral signal flag and return it to your team drop. Flag carriers can use normal movement. Vehicle boarding drops the flag. It drops on elimination, resets after 15 seconds unclaimed, and awards a verified delivery at the team zone. | First to 3 flag deliveries in the flag variant, or regular relay win rules in the capture variant. At the timer compare score and use a short contested overtime if needed. |
| Getaway | Recover designated fictional mission cars and bring them through marked gates to a team garage. An abandoned car can be reclaimed. Display the next waypoint and let a passenger contribute through applicable jobs. Start with one tested car and one route. | First to 2 accepted deliveries or timer lead. Reset destroyed or stuck objective cars to an approved spawn after a delay. |
| Courier | Grab a marked mission case and carry it to the extraction. All players can see the active drop and carrier identity in objective UI. Dropped cases reset after a short recovery window. | First to 2 extractions or timer lead. |

Declare eligible variants for each mission. Flag missions use Flag Relay, relay-hold and capture missions use capture Relay, drone missions use compatible variants. Car swap, escort gates, alternate destinations, chained handoffs and timed drops become available only after the matching variants are built. Use the 12 launch entries in MISSION_CATALOG.json as the first release scope. Add a starter objective for every eligible map/mode pairing in the board so players can make progress in their queue. Distinct and same-round checks in the catalog specify the actual progress condition. Match facts are temporary. Committed progress survives disconnect and restart.

## Comeback loop

- Give the player a quick first win within their control, such as 30 cumulative seconds on an active relay. Put the next two goals directly on the results screen.
- Keep main contracts available indefinitely. Rotate three optional bonus jobs every Monday using compatible existing missions. If the rotation changes, preserve all campaign progress. Let one solo-friendly job, one squad job and one map-tour job be active at a time. A missed week has no penalty.
- Offer squad requeue from results and capture a simple post-match scoreboard with flag deliveries, relay defense, drone assists and eligible vehicle escorts. Give crew credit for support actions and clearly mark who got credit.
- For 50 contracts, introduce variations after baseline playtests. Jobs 01–10 teach core objectives. Jobs 11–30 add routes and coordinated actions. Jobs 31–50 add squad chains and mastery. Gate special variants on implementation, not on calendar time.

## Credits and Robux

First-clear contract payouts are 140–650 Ops Credits. Base payouts start at 25 for a completed match with at least one verified objective contribution and 15 extra for a win. Add 50 for each of up to three weekly bonus jobs. These are provisional values. Cap repeat bonus claims by player, mission and week. Keep Robux and credits distinct.

| Earn with Ops Credits | Test price |
|---|---:|
| Carbon weapon wrap | 350 credits |
| Relay victory patch | 550 credits |
| Nightshift matte-gray paint | 900 credits |
| Three-map veteran armor finish | 1,450 credits and BL-024 completed |

| Optional Robux offer | Proposed test price |
|---|---:|
| Alternate fleet paint cosmetic | 99 Robux |
| BLACKLINE Founders Pack with a wrap, armor finish and victory pose | 199 Robux |
| Squad cosmetic bundle with coordinated paint styles | 299 Robux |

At first, sell one fixed-price cosmetic pack. Preview equipped visuals in first person and on the player's avatar. Keep exact pack contents visible. Reuse any existing verified purchase flow. Purchases and earns apply cosmetic inventory entries through the same server-owned unlock system. Gear perks, mission access, vehicle armor, damage and matchmaking are independent of purchases. Keep base cosmetics visually clear. No paid random rewards, expiring checkout timers or paywalls after matches.

## Claude implementation acceptance

1. Inspect existing maps and game systems. List actual map IDs, current mission event producers and vehicle readiness. Register map tags for FlagPedestal, TeamDrop, VehicleSpawn, DeliveryGate, Garage, CaseSpawn and ExtractionZone only where placed and playtested. Keep unfinished modes out of production selection.
2. Add typed objective events accepted from the existing server match systems. Use match and event IDs to prevent duplicate progress. Validate team, objective state, pickup ownership, path/gate sequence and score before emitting an event. Keep unique map/target counts and same-round chains separate from cumulative totals. For assist credit use the target and a short time window. Use stable unique opposing player IDs. Ignore repeated farming contributions that fail existing eligibility rules.
3. Keep persistent campaign progress, profile balance, owned cosmetics, claimed IDs and current bonus period. Use atomic claims to update balance and claim state together. Grant cosmetics through existing verified purchase handling. Keep the deployable 12 missions flagged in the catalog. The remaining 38 are backlog, even if a similar event already exists.
4. Build three client views: Ops Board with trackers and honest eligibility, in-round waypoint/flag/case/car status, and results with objective contribution, unlock progress and squad requeue. Check on PC and mobile. Keep purchases in a clearly labeled optional shop and suppress purchase prompts during match play.
5. Test two-client flag drop and reset, valid vehicle gate order, case extraction, two players racing one claim, reconnect progress, completed match without a qualifying objective, existing match modes and map voting, and cosmetic purchase restoration. Test in-game with actual opponents and on at least one phone. Log current model, device, match ID and outcomes. Return a working Studio patch and list features still pending.
6. Compare beta results by map and device using first-match completion, immediate second-match rate, day-one return among new players, first cosmetic redemption, and shop preview-to-purchase rate. Compare against the current version before adding more paid offers.

No live Studio or Roblox implementation is included in this design package.
