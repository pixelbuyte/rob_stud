# BLACKLINE player flow: two-client Studio test plan

This plan checks `docs/blackline/FLOW_SPEC.md` end to end:
OPENING → HQ → QUEUE → MAP VOTE → BRIEFING + LOADOUT → LIVE MATCH → RESULTS → PLAY AGAIN / RETURN TO HQ.
Nothing in it has been run yet. Tick a step only after you have watched it happen in Studio, and write down
anything that differs.

## 0. Setup

1. Sync the code: `node tools/studio/sync.mjs --studio <id>`.
2. Make sure the place has at least two of the vote pool arenas in `ServerStorage.CrosswireArenas`:
   Blacksite, District09 and Frostline. In a solo Play session, type `/cwmaps` in chat. With only one of them
   the vote is skipped (that is correct behaviour, but most of the steps below need a real vote).
3. Studio → Test → Clients and Servers → **2 players** → Start. You get a Server window and the windows
   Player1 and Player2.
4. Keep the Server window's Output open. Useful commands:
   * In either client's chat: `/cwflow` (session phase, queue and every FlowState), `/cwstate`,
     `/cwtime <s>` (seconds left in the current phase), `/cwend` (end the current phase now),
     `/cwreward`, `/cwbots off|<n>`.
   * In the Server command bar: `game.ServerStorage.CrosswireDev:Invoke("/cwflow")`.
   * In a client command bar, a remote can be fired directly, for example
     `game.ReplicatedStorage.CrosswireNet.ResultsRequest:FireServer()`.
   * To watch attributes, select `Players.Player1` in the Server window's Explorer and look at its
     Attributes (FlowState, QueuedAt, Credits, XP, Level, Equipped_*, M_*, DailyReadyAt, Setting_*), and select
     `ReplicatedStorage.CrosswireState` for SessionPhase, SessionId, SessionArena, SessionEndsAt,
     ResultsEndsAt, QueueCount, QueueNeeded and the Vote* attributes.
5. `Config.Match.MinPlayers` is 2, so the two clients start a session together. `/cwduo` sets it to 2 again
   if an earlier test changed it.

## 1. Join and Opening

| # | Do | Expect |
|---|---|---|
| 1.1 | Start the test. | Both clients show the OPENING screen (BLACKLINE wordmark, a status line) over the HQ establishing shot. FlowState = `Opening`. No HUD, no touch controls, no weapon model. |
| 1.2 | Wait. | The status moves through LOADING PROFILE / PREPARING HQ / SYNCING to READY within a few seconds. Credits, XP and Level attributes appear on the Player (Output warns once that DataStores run in memory; that is expected in Studio). |
| 1.3 | Press ENTER HQ on Player1, press Enter (keyboard) on Player2. | FlowState = `HQ`. The character stands on an HQ pad, third-person camera, mouse free. The HQ screen shows Credits and Level top right, the DEPLOY panel with FIND MATCH, LOADOUT / OPERATORS / SETTINGS, and SHOP / DAILY SUPPLIES on the left. |
| 1.4 | Click and press G, Q and 1/2/3 in HQ. | Nothing fires and no gadget is used (no remotes accepted; no viewmodel). |
| 1.5 | Walk up to the command table and face the DEPLOY tablet, then the LOADOUT tablet. | Only the prompt you face shows ("Deploy" / "Loadout", object "Command Table"). Deploy outlines the DEPLOY panel; Loadout opens the loadout editor. |

## 2. Cancel and rejoin the queue

| # | Do | Expect |
|---|---|---|
| 2.1 | Player1: FIND MATCH. | FlowState = `Queued`, `QueuedAt` set. The panel shows SEARCHING 00:0x counting up, `1/2 PLAYERS`, WAITING FOR PLAYERS and CANCEL. QueueCount = 1, QueueNeeded = 2. The DEPLOY tablet reads `SEARCHING 1/2` and the personal line `SEARCHING 0:0x`. |
| 2.2 | Player1: CANCEL. | FlowState = `HQ`, `QueuedAt` removed, QueueCount = 0. FIND MATCH is back. Equipped_* attributes unchanged. |
| 2.3 | Player1: FIND MATCH again, then press it rapidly several more times. | One queue entry only (QueueCount = 1); the SEARCHING clock restarts from 0. No error toast. |
| 2.4 | Player1: CANCEL and FIND MATCH quickly three times in a row. | Ends in whichever state was pressed last; QueueCount always matches the number of Queued players (`/cwflow`). |
| 2.5 | Player2: FIND MATCH while Player1 is queued. | Both get a "MATCH FOUND" toast and the session starts (step 3). |

## 3. Map vote: change a vote, a tie, nobody voting

| # | Do | Expect |
|---|---|---|
| 3.1 | Session starts. | SessionPhase = `Voting`, both FlowState = `Voting`, SessionId increased by 1. The vote screen shows one large card per pool arena that exists (thumbnail, name, description, live count), the mode, the countdown (20 s) and `0/2 VOTED`. The Center screen on the command table shows MAP VOTE and the counts. |
| 3.2 | **Change a vote.** Player1 taps card A, then card B. | A gets the orange outline and YOUR VOTE, then B gets them and A loses them. Counts: A 0, B 1. `0/2` → `1/2 VOTED`. The `CrosswireVote` attribute on Player1 follows the pick. |
| 3.3 | **A tie.** Player2 picks card A and both keep their votes until the timer ends (or `/cwend`). | 1–1. The Output prints `map vote round N -> <id>` with A or B (ties are broken at random). Both clients show the same winner reveal (NEXT MAP ..., the winner outlined, the others faded) for about 3.5 s, over the briefing. Repeat over a few sessions: both A and B should come up. |
| 3.4 | **Nobody votes** (next session): leave the vote untouched. | The winner is any pool arena, chosen at random; the flow carries on into the briefing. |
| 3.5 | Spam taps between two cards. | The highlight always ends on the last card tapped (the newest pick is sent after the client's send gap). |

## 4. Leaving during the vote

Run each variant in its own session.

| # | Do | Expect |
|---|---|---|
| 4.1 | **Player leaves the server.** During the vote, Player2 votes for a map, then in Player2's command bar run `game:GetService("Players").LocalPlayer:Kick("leave test")`. | Server Output shows no errors. Player2's vote disappears from the counts, the VOTED total becomes `x/1` (VoteEligible = 1). Player1's vote goes on and the session continues with Player1 plus bots. `/cwflow` lists only Player1 in the session. |
| 4.2 | **Both leave.** Repeat, kicking both clients the same way; the Server window keeps running. | The vote closes early, the session ends and SessionPhase returns to `Idle` (Server command bar: `game.ServerStorage.CrosswireDev:Invoke("/cwflow")`). No errors in the Output. |
| 4.3 | **Walk out without leaving.** During the vote, Player2's command bar: `game.ReplicatedStorage.CrosswireNet.FlowReturnHQ:FireServer()`. | Player2 goes to `HQ` (HQ screen, respawned on a pad), their vote is removed, VoteEligible = 1. Player2 can FIND MATCH again; the panel shows MATCH IN PROGRESS until the running session ends. |
| 4.4 | Rejoin after 4.1 (Studio: a new client cannot join a running Clients and Servers test, so do this in a published test server or skip). | The returning player starts at `Opening`, is not in the running session and keeps their Credits. |

## 5. Briefing, and the timer expiring with the loadout editor open

| # | Do | Expect |
|---|---|---|
| 5.1 | Vote closes. | SessionPhase = `Briefing`, FlowState = `Briefing` on both, SessionArena = the winner. The briefing shows the winner's landmark image, name, mode, one-line objective, the equipped primary and gadget, READY, EDIT LOADOUT, the countdown (15 s) and `0/2 READY`. |
| 5.2 | Player1: READY. | READY turns into `READY ✓`; both clients show `1/2 READY`; the Center screen shows `1/2 READY`. Pressing it again does nothing. |
| 5.3 | Player2: EDIT LOADOUT, pick a different primary (for example DMR14 Hunter) and a different Gadget 1. | The editor opens over the briefing; a small countdown strip with a BRIEFING button stays on top. The picks light up and `Equipped_Primary` / `Equipped_Gadget1` change on the server. The note reads SAVED FOR YOUR NEXT MATCH. |
| 5.4 | Player2: in the editor press SHOP, then close the shop. | The shop opens in place of the editor; closing it brings the editor back (still over the briefing, strip still on top). |
| 5.5 | **Timer expires with the editor open.** Player2 leaves the editor (or the shop from 5.4) open and does nothing until the countdown hits 0. | At 0 the editor (and the shop) closes on its own, the briefing hides, FlowState = `InMatch`, and Player2 spawns on the arena holding the primary picked in 5.3 with the gadget from 5.3 in slot 1. The mouse is locked to first person, the cursor is hidden, and no menu is left on screen. |
| 5.6 | Repeat 5.5 but change the primary in the last second before 0. | The new primary is either already the spawned weapon or, if the pick reached the server during PreMatch, swapped into the hands at once. Never a stuck "pending" card or a missing weapon. |

## 6. Match, deaths and the drone during transitions

| # | Do | Expect |
|---|---|---|
| 6.1 | Match starts. | SessionPhase = `Match`, Phase PreMatch → Active. Both players are on opposite teams (bots fill to 4v4). HUD, controls and the gadget buttons show the real equipped gadgets. Tab (or the list button on touch) shows the scoreboard with M_Kills / M_Deaths / M_Captures / objective time; your row is highlighted. |
| 6.2 | Player1 eliminates Player2. | Kill feed, Player2 respawns on the arena after 5 s. Player1 M_Kills + 1, Player2 M_Deaths + 1. |
| 6.3 | Player2 launches the recon drone and keeps flying, then end the match (`/cwend`). | PostMatch banner (TEAL/AMBER WINS or DRAW, status MATCH OVER). The drone is removed and Player2's camera returns to first person on foot; no stuck drone camera or drone controls. |
| 6.4 | Next session: Player2 dies just before the match ends (`/cwtime 3`, then get eliminated). | When results open Player2 respawns in HQ (not on the arena), with no weapon, no ForceField visible, and the Results screen showing. |
| 6.5 | During any session phase, press Esc → Reset Character in HQ (as a player who is in HQ). | Back on an HQ pad within about 2 s, still unarmed, FlowState unchanged. |
| 6.6 | **Match tie.** Next session: keep the score level and let the time run out (`/cwtime 5`). | SUDDEN DEATH for 30 s (`/cwtime 5` again to shorten); no score → outcome Draw for both on the results screen. |
| 6.7 | While a session's match is running, a third state check: Player in HQ (from 4.3) watches. | The HQ player sees no HUD, no Core marker, hears no score sounds, and the command table Center screen shows MATCH LIVE with the score and clock. |

## 7. Results: payload, reopen with no double rewards, PLAY AGAIN / RETURN TO HQ

| # | Do | Expect |
|---|---|---|
| 7.1 | Match ends. | After about 3 s on the arena: SessionPhase = `Results`, FlowState = `Results` on both, both characters respawn in HQ. The screen shows the outcome (Victory / Defeat / Draw, matching the teams), the map, the final score, a per-team player table (bots included), your captures and objective time, `+XP` and `+Credits`, a level bar, PLAY AGAIN and RETURN TO HQ, and a 25 s countdown. |
| 7.2 | Check the numbers. | XP = 100 + 50 × kills + 150 × captures + 2 × objective seconds + 200 on a win; Credits = XP // 10. The Credits and XP attributes went up by exactly those amounts (note the values for 7.3–7.5). |
| 7.3 | **Reopen.** Player1's command bar: `game.ReplicatedStorage.CrosswireNet.ResultsRequest:FireServer()` (twice, a second apart). | The same payload arrives again: identical numbers on screen, the level bar does not replay, Credits / XP attributes unchanged. |
| 7.4 | **No double rewards.** Chat `/cwreward` during or after the results. | The Output reply lists each session player with `(unchanged, OK)`. Any `(CHANGED: double reward!)` is a failure. |
| 7.5 | Player1: PLAY AGAIN. | Player1 goes to `Queued` (HQ screen with SEARCHING and CANCEL), the results close for Player1 only. Player2 still sees the results. |
| 7.6 | Player2: RETURN TO HQ. | Player2 goes to `HQ`. Because nobody is left on the results screen, the session ends early: SessionPhase `Idle`, ResultsEndsAt 0. |
| 7.7 | Player2: FIND MATCH. | A new session starts at once with both players (SessionId + 1). The old results payload is not shown again. |
| 7.8 | **Timeout.** In a later session, neither player touches the results screen. | When the countdown ends both go to `HQ` and the session returns to `Idle`. `/cwtime 3` shortens the wait. |
| 7.9 | After 7.8, run `/cwreward` again. | Still `(unchanged, OK)` for every player. |

## 8. Phone layout (device emulator)

Run once on the client in the device emulator at 667x375 (iPhone SE / 8 landscape) and once on a large phone.

* Opening, HQ, vote, briefing, loadout editor, shop, settings, results and scoreboard fit the screen with no
  clipped buttons; every button is at least 44 px tall.
* In HQ the Roblox thumbstick and jump button work and nothing of ours sits on them.
* In the match the BLACKLINE controls replace the Roblox thumbstick, and the Roblox thumbstick comes back in HQ.
* On a real phone, check the frame rate in HQ and in a full match before release.

## Failure notes

Write down, for every failure: the step, both FlowState values, SessionPhase (`/cwflow`), and the Output lines
around it (server and client).
