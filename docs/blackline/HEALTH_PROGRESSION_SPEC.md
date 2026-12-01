# BLACKLINE health recovery, Field Medkit, levels and career (owner spec, 2026-11-30)

Reference image: `docs/blackline/reference/ui_recover_medkit_results.png`
(01 Recover HUD, 02 Field Medkit shop preview, 03 Match results). Copy the layout ideas in our own art.
Numbers are launch values for playtesting; put every one in `Config` or `Progression`, not inline.

## 1. Damage, recovery and the Field Medkit

| Event | Server rule | Player sees |
|---|---|---|
| Take damage | HP updates at once. Every hit restarts a 5 s recovery delay. | The bar drops; a faint trailing segment briefly shows the HP lost. |
| 5 s with no damage | Restore 5 HP/s up to 100. | The bar fills and shows "Recovering · +5 HP/s"; the label hides at full HP. |
| Use Field Medkit | Restore up to 25 HP over 2 s. Passive regen pauses during use. Damage interrupts the heal. | The avatar opens the pouch; a progress ring and the real HP gained show beside the health bar. |
| Respawn | Back to 100 HP. An equipped medkit gets 1 charge per life. | The previous life's damage effects, recovery timer and heal animation are cleared. |

Example: at 40 HP with no further hits, recovery starts 5 s after the last hit and reaches 100 HP 17 s
after it. With the medkit: 40 -> 65 HP in 2 s.

Rules:
- The server owns HP changes, the regen timer, medkit charges and the heal. Check for any existing passive
  healing (Roblox's default `Health` script in characters included) and remove it so two timers can't stack.
- Bots use the same regen.
- A medkit tap at full HP does nothing and keeps the charge. An interrupted heal spends the charge (one
  charge per life) and stops healing at once.
- Eliminated players stay eliminated until respawn; regen never revives.
- Count real HP restored (a medkit at 90 HP records 10 HP healed) for the stats.

Shop: `field_medkit` under Armory -> Gadgets, one-time 500 CR. Preview shows the buyer's own avatar holding
the pouch (existing armory preview). Description: "Restore up to 25 HP over 2 seconds. Taking damage
interrupts healing. One charge per life." After purchase the button is EQUIP (slot 4). Selecting slot 4
holds it; FIRE / Use activates it. The slot card shows the charge count (1 / 0).

## 2. Levels and XP

- Start at Level 1. XP to go from level L to L+1 = 250 * L (L1->2 = 250, L4->5 = 1,000). Leftover XP
  carries forward.
- Max HP and regen speed never change with level.

| Match event | XP |
|---|---|
| Complete a match | 100 |
| Win | +100 |
| Credited elimination | +50 |
| Credited assist | +25 |
| Completed objective capture (relay / Core) you took part in | +75 |

Worked example: win, 6 eliminations, 3 assists, 1 capture = 100 + 100 + 300 + 75 + 75 = 650 XP.
Level 4 at 420 / 1,000 -> Level 5 at 70 / 1,250.

Credits stay on their own line (the existing earnings table in EQUIPMENT_SPEC.md section 6).

| Level | Reward (cosmetic only) |
|---|---|
| 2 | District 09 player banner |
| 5 | Field Medic pouch skin |
| 10 | Second saved loadout preset |
| 15 | Animated relay emblem |
| 20 | Veteran operator outfit |

Rewards are unlock flags in the profile; build the flags, the results callout and the Career list. The
art for each reward can be a placeholder until it's modelled.

## 3. Where stats appear

- In match: HP beside the quickbar (exists). Medkit charge on its slot. Hold podium / Tab for the live
  scoreboard (exists): eliminations, deaths, assists, objective.
- Results: XP bar animating to the new level, any level reward unlocked, CR earned on its own line, and
  "This match": eliminations, deaths, assists, captures, medkit HP restored. Plus a "Career" box: matches,
  wins.
- HQ -> Career (new screen, phone-readable): level and progress to the next reward, matches, wins, win
  rate, eliminations, deaths, assists, captures, lifetime medkit healing.

Persistence: save each player's match result once per match id (reuse the existing reward-once guard).

## Acceptance tests
1. A second hit restarts the 5 s delay.
2. An interrupted medkit stops healing and spends one charge only.
3. An eliminated player stays down until respawn.
4. Run the Level 4 -> 5 example and rejoin: 70 XP remainder, pouch skin unlocked, career stats and CR
   balance persist (in Studio DataStores fall back to memory, so check persistence in a published test).
