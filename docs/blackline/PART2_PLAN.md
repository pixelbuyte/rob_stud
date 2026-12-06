# BLACKLINE Part 2: retention and shop (owner request 2026-12-05)

Built by the main session only (owner: "just use this session"). Small, easy systems first; no new maps.
Reference boards: the owner's 12 uploads of 2026-12-03 (progression UI, shop, seasons, armory, social, HQ).
Progress page: https://claude.ai/artifact/9rFZjkEsnLdNmNcjDYuJck (slug 47a98797-c150-43f3-bfe4-9c018996570d),
source docs/blackline/showcase_build/index.html: update its Part 2 table after each step.

| # | Step | Estimate (this session) | Status |
|---|---|---|---|
| 1 | Contracts + challenges: 3 daily / 7 weekly picked from Luau templates (no AI API), progress from existing match events (eliminations, wins, assists, captures, revives, medkit heals), XP + Credits rewards, server-validated claims, missed days never punish, contracts panel in the Armory + results screen line | ~1 day | **done**: tracking, rewards, saving (3/3 test) + Armory CONTRACTS window (10 rows checked in Studio); results-screen line uses the existing "Contract complete" notice |
| 2 | Weapon mastery (per-weapon XP from eliminations, levels 1-20, cosmetic rewards) + achievements (30, including hidden) | ~1 day | **done**: 16 weapons level 1-20 from kills (melee powers count for their melee), Credits at 5/15/20 and a family charm at 10 (the 4 lane charms); 30 achievements (3 hidden) paid once; Armory PROGRESS window; `tools/studio/playtest-mastery.mjs` 10/10, contracts 3/3 |
| 3 | Shop extras: the 4 AR-47 skins on sale for Credits, collections, wishlist, purchase history | ~1 day | **done**: 6 skins on sale (Desert Line, Arctic Ghost, Crimson Authority for the AR-47 and P-9; the 2 Obsidian skins are held for the Season 01 pass), applied in first person, third person and the Armory preview; equip / remove; wishlist star; purchase history; MY ITEMS window (collections, wishlist, history); `tools/studio/playtest-shop.mjs` 10/10 |
| 4 | Season 01 "Obsidian Protocol" battle pass: 50 tiers, free track live, premium track built but sold only after the owner creates the Robux product (id 0 = coming soon), config-driven seasons | ~1-1.5 days | **done**: shared/Season.luau (S01 Obsidian Protocol, 2026-12-01 to 2027-03-01, 50 tiers x 1,000 XP); season XP = all profile XP earned in the season; free track pays automatically (Credits, Cyan + Crimson tracers, P-9 Obsidian at 25, AR-47 Obsidian at 50); premium track pays retroactively once bought; SEASON window in the Armory header; premium shows "Coming soon" until the owner sets `premiumProductId`; `tools/studio/playtest-season.mjs` 7/7 |
| 5 | Catch-up bonus (+50% season XP after a missed week) and level-up / unlock screens polish | ~0.5 day | **done**: a player who skipped a whole season week (or joined after week 0) gets +50% season XP from a bonus pool of 1,500 XP per missed week (max 4,500), with a "Welcome back" notice and a CATCH-UP line in the SEASON window (`Season.Catchup`); new unlock banner (`src/client/UI/UnlockBanner.luau`) for level ups, season tiers, mastery rewards and achievements outside a match (in a match they stay toasts), queued one at a time; dev `/cwsweek <n>`; `tools/studio/playtest-catchup.mjs` 10/10, season 7/7 |
| later | Ranked divisions, parties, clans, friend invites, HQ rooms (range, drone course, trophy room, workshop), Operations missions | 3-5 days each group | later |

Rules: server owns all progress; Credits only (no Robux spend without the owner); every step gets a
tools/studio playtest script and a commit; publish only when the owner says so.
Usage: Max plan weekly limit; if it runs out, a scheduled prompt resumes after the reset.
