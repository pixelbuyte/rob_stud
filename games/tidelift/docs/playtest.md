# TIDELIFT playtest checklist (Milestones 1–3)

Run this in Roblox Studio after every change that touches gameplay. Record each result in the
table at the end. A row is **Passed** only when someone actually ran it in Studio or on a device.
Reading the code is not a pass. Expected values come from `GAME.md` and `src/shared/GameConfig.luau`.

## Before you start

1. From `games/tidelift`, run `rojo serve`. In Studio, open your working place and use
   **Plugins → Rojo → Connect**.
2. Check that `Lighting.Technology` is `Future`, `Workspace.StreamingEnabled` is off, and that the
   place has no Baseplate part or spare SpawnLocation (see `README.md`).
3. Open **View → Output**. Any red error at any step is a failure: copy it into the Notes column.
4. Write the Studio version and the commit you tested at the top of the results table.

## Milestone 2 changes to the Milestone 1 rows

Sections 1–5 are the Milestone 1 rows. Keep running them as regressions, but read them with these
Milestone 2 changes (`GAME.md`, "Milestone 2 contracts"):

- 1.3, 1.10, 3.4 and 3.7: the objective reads **Hook a pod** (was **Hook the pod**).
- 1.8, 1.9, 2.8 and 3.3: one delivery no longer ends the run. The debrief reads "Pods delivered
  n of 3"; the win needs two pods (section 6).
- 1.4, 1.7, 2.4: there are three ferry pads. The default drop target is still "Ferry pad"
  (middle). **Mark landing** marks the first empty pad.
- 3.11: each run has three pods and three ferry pads, and the layout alternates.
- 3.8: the reset now follows the tide (feet more than 0.25 below the surface for 3 s).

## 1. One client (Test → Play)

1. **Boot.** Press Play. The Output shows no red errors. `Workspace.TideliftRuntime` exists, and
   so does exactly one `ReplicatedStorage.TideliftNet` folder.
2. **Spawn sees the goal.** You spawn on the safe dock facing the training platform. Without moving
   the camera you can see the pod on the yellow pickup ring, the crane gantry and the ferry. The
   objective reads **Start rescue**.
3. **Start.** Press the HUD **Start** button, or use the **Start rescue** prompt at the rescue
   board. The phase becomes Running. The timer starts at 6:00 and counts down. The objective reads
   **Hook the pod**.
4. **Claim.** Walk to the yellow console a few steps away and use **Operate crane**. The crane
   buttons appear (**Target**, **Hook/Drop**, **Exit**). The training pad is highlighted in the world
   and labelled "Training pad".
5. **Hook.** Press F (or **Hook/Drop**). The hook rises if needed, travels above the pad, lowers,
   pauses with a latch click and light pulse, then lifts the pod to carry height. The objective
   reads **Drop on the ferry**, and the target is now "Ferry pad".
6. **Carry.** During travel the pod hangs centred under the hook, the cable length follows the
   hook, and nothing jitters or snaps.
7. **Drop.** Press F again. The hook travels to the ferry, lowers until the pod base sits on the
   ferry pad, pauses, releases and retracts. The pod stays visible on the ferry.
8. **Win.** About 1.5 s after the release, the debrief shows **Rescue complete**,
   "Pods delivered 1/1", the run time, your credits and a **Run Again** button.
9. **Exactly one delivery.** The debrief shows "Pods delivered 1/1", never 2/1. The pod is on the
   ferry and not also on the training pad.
10. **Run again.** Press **Run Again**. A fresh run starts: pod back on the training pad, timer at
    6:00, nobody on the console, objective **Hook the pod**.
11. **Debrief timeout.** Finish another run and press nothing. After about 20 s the game returns to
    Dock and the objective reads **Start rescue**.

## 2. Two clients (Test → Clients and Servers → Local Server, 2 players)

1. **Matching state.** Start a run on client 1. Both clients show the same phase, timer (within
   about 1 s) and objective, with the pod in the same place.
2. **One owner.** Client 1 claims the console. Client 2 does not see the **Operate crane** prompt,
   or gets a denied cue if it tries. Only client 1 sees the crane buttons. Client 2's HUD names the
   operator ("Crane: <name>").
3. **Matching crane.** Client 1 hooks and carries. On both clients the hook, cable and pod move
   together along the same path and stop in the same place. Compare them side by side.
4. **Partner ping.** Client 2 uses **Mark landing** at the ferry spotter post. Both clients see a
   marker and label on the ferry pad for about 5 s. Client 2 uses it again right away: there is
   still only one ping from client 2. **Mark pickup** at the training spotter post works the same
   way.
5. **Exit handoff (idle).** Client 1 hooks the pod, waits for the motion to finish, then presses
   **Exit** (Backspace). The pod stays on the hook. Client 2 claims the console and drops the pod on
   the ferry. The run completes once.
6. **Exit during motion.** Client 1 starts a hook or drop, then presses **Exit** mid-motion. The
   motion cancels: an undelivered pod returns to the training pad, the hook rises, and the console
   is free.
7. **Disconnect handoff.** Client 1 claims and hooks, then closes its window. Within a second the
   console is free on client 2. Client 2 claims and finishes the run alone.
8. **Remaining player finishes.** After step 7 the debrief on client 2 shows **Rescue complete**
   with 1 delivery, and the credits include client 2.
9. **Leaving range.** Client 1 claims, then walks more than 10 studs from the console. The console
   releases. Client 1's crane buttons disappear.

## 3. Edge cases

1. **Double activation.** Press F twice quickly, and also double-tap **Hook/Drop**. Only one motion
   runs; the second press is rejected. While the crane is moving, F does nothing except a denied
   cue.
2. **Console race.** With two clients, both use **Operate crane** at the same moment. Exactly one
   becomes operator, and both clients agree who it is.
3. **Timeout during travel.** Set `RoundSeconds = 30` in `GameConfig.luau` for this test only. Hook
   the pod and start the drop so the deadline falls during travel. The motion cancels, the pod
   returns to the training pad, and the debrief shows **Out of time** with "Pods delivered 0/1". Set
   `RoundSeconds` back to `360` and check that `GameConfig.luau` has no leftover change.
4. **Disconnect during latch.** With two clients, client 1 presses Hook and closes its window while
   the hook is lowering onto the pod or paused on it. There is one consistent outcome: the pod is on
   the training pad (not floating, not doubled), the hook rises, and client 2 sees **Hook the pod**
   and can claim.
5. **Disconnect during drop.** Client 1 starts a drop and closes its window during travel or
   lowering. If it closes before the release, the pod returns to the training pad. If it closes
   during the final retract after the release, the delivery stands and the run completes. Either
   way client 2 sees one outcome and at most 1 delivery.
6. **Late join.** Start a run with one client, then add a second client while the run is going. The
   new player spawns on the safe dock and sees the current objective and timer in sync, plus the
   note "Rescue in progress. You will join the next run." The player is part of the next run. If your Studio version cannot add a
   client to a running Local Server, test this in a Team Test or a private server and say which in
   the notes.
7. **Replay keeps the HUD in sync.** With two clients, finish a run and press **Run Again** on one
   client only. Both HUDs show the fresh run (timer 6:00, **Hook the pod**, no operator, no pings),
   and no buttons are left over from the last run.
8. **Fall into the water.** Jump over a rail into the water. About 3 s later you are back on the
   safe dock. If the operator falls in, the console releases.
9. **Reset crane prompt.** Hook the pod, wait for the motion to finish, then press **Exit** (the pod
   stays on the hook). Hold R (gamepad Y, touch: hold the prompt) on **Reset crane** for 1 s. The
   pod returns to the training pad and the hook returns home. While someone is operating, and
   during the debrief, the **Reset crane** prompt is hidden.
10. **Keys while operating.** While operating near the console, tap E and R: E only cycles the
    target and no prompt fires (not **Operate crane**, not **Reset crane**). Esc still opens the
    Roblox menu.
11. **Two runs in a row.** Play three runs back to back. Each starts clean: one pod, one ferry pad,
    no extra markers, and no rising count of warnings in the Output.
12. **Console prompt is reachable.** With the crane at rest (pod on the training pad, hook home), the
    **Reset crane** prompt is hidden. Stand on the east side of the console, between it and the
    small yellow reset block, and tap E: you become the operator. Then make the crane stall (hook
    the pod and **Exit**): **Reset crane** appears on R next to **Operate crane** on E, and a tap of
    E from the same spot still claims the console with the pod kept on the hook.

## 4. Mobile emulation (Test → Device)

Do every step on an **iPhone SE** (small screen) and on a **tablet** (for example an iPad), in
landscape.

1. **Buttons reachable.** **Target**, **Hook/Drop** and **Exit** can be tapped without stretching.
   None of them overlaps the thumbstick (bottom left) or the jump button (bottom right).
2. **Start and Run Again.** The HUD **Start** and **Run Again** buttons can be tapped, and so can
   the world prompts.
3. **Labels fit.** No button or HUD text is cut off, wrapped mid-word or too small to read. The
   objective and timer stay readable.
4. **Camera.** While operating, the camera can see the hook and the ferry without the player
   fighting it.
5. **Full run.** Do one full run using touch only: start, claim, hook, drop, Run Again.

A real phone is still needed after emulation passes. Record it as a separate row.

## 5. Gamepad (any connected controller)

1. **Start.** Reach the HUD **Start** button with native UI navigation and press it.
2. **Operate.** Claim with the prompt button. L1/R1 cycle the target and X hooks or drops. X never
   triggers a prompt while operating.
3. **Exit.** B leaves crane mode. The crane buttons disappear and walking works. With the pod left
   on the hook, holding Y at the reset block resets the crane.
4. **Replay.** Reach **Run Again** with UI navigation and start a new run.

## 6. Milestone 2: one client (Test → Play)

Timer values assume `RoundSeconds = 360`: stage 1 starts at 4:30 left, stage 2 at 3:00, stage 3
at 1:30, each warning 15 s earlier.

1. **Boot.** No red errors. `Workspace.TideliftRuntime` has the `Blocks` and `Gates` folders and
   three pods (`Pod1`, `Pod2`, `Pod3`), and its `LayoutVersion` attribute is 2.
2. **Spawn view.** From spawn, without moving the camera, you see the crane, the pod on the
   training ring, the ferry, and the "2" sign on the gate apron. The HUD reads **Start rescue** and
   "Next run: Pier run".
3. **Layout A at the dock.** Pods sit on the training pad, the warehouse floor (west end of the
   warehouse) and the pier end. The pier head and sunken bay are empty.
4. **Start.** The HUD shows "Pods saved 0 of 3 · 2 needed", "Tide calm · rises in 1:30" and
   **Hook a pod**.
5. **Targets.** Claim the console. **Target** cycles only the three pickups holding a pod. After a
   hook it cycles only the empty ferry pads.
6. **Two saved.** Deliver two pods. A "Two saved" toast appears, the objective reads **Two saved:
   pull the ferry lever or go for the third**, and the **Finish run** prompt appears at the ferry
   lever by the "FINISH" sign.
7. **Lever.** Hold E for 1 s at the lever. The debrief shows **Rescue complete** and "Pods
   delivered 2 of 3", and credits include "Pulled the ferry lever".
8. **Third pod.** In another run, deliver all three. The objective shows **All three saved**, then
   about 1.5 s later the debrief shows "Pods delivered 3 of 3".
9. **Layouts alternate.** **Run Again** gives layout B: "Warehouse run", with pods on the training
   pad, the pier head and the sunken bay. The run after that is layout A again.
10. **Stage 1.** At 4:45 the tide row shows the "!" badge and "Tide rising in 15 s: Pier and
    causeway" (readable with sound off and in greyscale). At 4:30 the water rises for about 8 s
    and covers the pier deck and causeway. The dock, ferry and loop stay dry.
11. **Stage 2.** At 3:00 the training deck goes under. In layout B the sunken bay pod's billboard
    reads "Flooded", it leaves the target list, and the toast reads "A pod went under at Sunken bay".
12. **Stage 3.** At 1:45 the warehouse gate opens by itself and its prompt disappears. At 1:30 the
    warehouse floor and apron go under. In layout A the pier end pod floods. The training pod
    stays hookable, with its top just above the water.
13. **At-risk billboards.** From the start of a run, the at-risk pod shows "Floods at tide 3"
    (layout A) or "Floods at tide 2" (layout B), then "Floods in N s" during that warning.
14. **Water reset.** After the debrief (or on **Run Again**) the water drains back to its start
    level in about 4 s.
15. **Standing in water.** Stand on the pier deck when stage 1 starts. About 3 s after the water
    covers your feet you respawn on the dock. Jumping on the spot does not stop the timer: keep
    hopping on the flooded deck and you still respawn after about 3 s of wet time.
16. **Escape ramp.** Stand at the pier end spotter post when the stage 1 warning starts. Walk up
    the escape ramp to the pier head before the water arrives, and stay dry.
17. **High loop.** At stage 3, with the gate shut, walk from the dock to the warehouse loft and to
    the pier head without touching water.
18. **Gate.** On the apron, use **Open gate**. The panel slides down into the floor in about 1 s,
    the prompt reads **Close gate**, and you can walk through. About 12 s later it closes by
    itself. Open and close it again from inside the warehouse.
19. **Gate never closes on a player.** Stand in the doorway and use **Close gate**: the toast reads
    "Someone is in the doorway" and the gate stays open. Wait in the doorway past the 12 s: it only
    closes after you step away.
20. **Timeout with two delivered.** Deliver two, do not pull the lever, and let the timer reach
    0:00. The debrief shows **Rescue complete**, "Pods delivered 2 of 3".
21. **Timeout with one delivered.** Deliver one and let the timer run out: **Out of time**,
    "Pods delivered 1 of 3".
22. **Release mid-motion returns that pod.** In layout A, hook the warehouse floor pod and press
    **Exit** during travel. That pod returns to the warehouse floor, not to the training pad.
23. **Lever rules.** With 0 or 1 delivered, the lever prompt is hidden. With two delivered and the
    third pod on the hook, the lever gives "Land the pod first" and the run continues.
24. **Spotter posts.** The loft post marks this layout's warehouse pod. The ferry post marks the
    first empty pad. The pier end post shows only in layout A, the pier head post only in layout B.

## 7. Milestone 2: two clients (Local Server, 2 players)

1. **Matching water.** During a rise, both clients show the water at the same height (side by side)
   and the same pod billboards.
2. **Matching gate.** Client 1 opens the gate. Client 2 sees the panel move at the same time. While
   it is still moving, client 2 cannot walk through; once it is fully open, they can.
3. **Gate from both sides.** Client 1 on the apron and client 2 inside the warehouse can each open
   and close it.
4. **Disconnect during a lift.** Client 1 hooks `Pod2` and closes its window during travel. `Pod2`
   returns to its own socket. Client 2 claims and finishes the run.
5. **Idle handoff with three pods.** Client 1 hooks the third pod, waits, then presses **Exit**.
   Client 2 claims and lands it. Delivered counts go up by one only.
6. **Lever race.** With two delivered, both clients hold the lever at the same moment. One debrief
   appears, one "pulled the ferry lever" toast, and one player gets the credit.
7. **Late join during a flood.** Client 2 joins at stage 2. They see the water already at the
   stage 2 level, the gate in the same state as client 1, the layout label and the spectator note.
8. **Spotter swept away.** Client 2 stands at the pier end post (layout A) when stage 1 floods.
   They respawn on the dock about 3 s later. Client 1 keeps the console.
9. **Last participant leaves after two.** Client 2 joins late as a spectator. Client 1, the only
   participant, delivers two and closes its window. Client 2 sees **Rescue complete**, "2 of 3".
10. **Credits.** The debrief gives each player their own lines ("Landed 2 pods", "Opened the gate",
    "Called a pickup", "Pulled the ferry lever"). No ranking.

## 8. Milestone 2 edge cases

1. **Hook races the flood.** In layout B, start a hook on the sunken bay pod about 1 s before
   stage 2 (timer 3:01). The latch fails with "That pod is under water", the hook recovers, and the
   operator keeps the console. On both clients the flooded pod stays on its socket: it never lifts
   with the hook before snapping back.
2. **Returned onto a flooded socket.** In layout A, hook the pier end pod just before stage 3. After
   the stage starts, press **Exit** while the hook is moving. The pod goes back to the pier end
   and shows "Flooded". The objective still counts the other two pods.
3. **Run Again after stage 3.** The gate unlocks and closes (if the doorway is clear), the water
   drains, and pods sit on the other layout's sockets.
4. **Three runs in a row.** Layouts go A, B, A. Each run starts with three pods, dry floors, no
   extra parts, and no rising count of warnings in the Output.
5. **Sunken bay.** At base water, jump over the bay rail into the bay. Climb out by the step in the
   south-west corner with two short jumps.
6. **Under the ramps.** Walk under the loft ramp and the pier escape ramp: no stuck spots, and the
   camera does not get trapped. Orbit the camera along the sides of the loft ramp (west face, by the
   loft exit) and the shortcut ramp (both ends): no flickering patch where a ramp side meets a slab.
7. **Wall tops.** From the west loop arm, try to jump onto the warehouse wall top (5 studs up). Note
   whether players can walk the walls (known risk).
8. **Clearance.** Watch the carried pod on the longest trip (warehouse floor to the right ferry
   pad, about 9 s). It never touches a wall, sign, rail or gauge.

## 9. Milestone 2 on touch and gamepad

1. **Hold prompts.** The ferry lever (hold 1 s) and the gate prompt work on touch and with a
   gamepad.
2. **HUD fits.** On an iPhone SE in emulation, the rescue row, tide row and warning badge fit
   without overlapping the crane buttons, the thumbstick or the jump button.

## 10. Milestone 3: one client (Test → Play)

Contracts: `GAME.md`, "Milestone 3 contracts". Studio has no access to DataStores until the place is
published and **Game Settings → Security → Enable Studio Access to API Services** is on. With it off,
the game runs in memory mode: bolts, unlocks and paints work for the session and nothing is saved.
Rows 10.1–10.9 work either way; rows 10.10–10.12 need it on. Studio always uses the separate store
`TideliftPlayerData_Studio_v1`, never the live one.

1. **API access off.** Press Play. The Output shows exactly one `[PlayerData] DataStore unavailable
   in Studio ...` warning and no red errors. Top left: "0 bolts", the **Locker** and **Invite
   friends** buttons, and the banner "Studio test: progress is not saved".
2. **Full run pays 70.** Deliver all three pods. The debrief line counts up to "+70 bolts · Total 70"
   in under a second, with no flashing. Back in the Dock the panel reads "70 bolts". During the run
   the progress cluster (bolts, buttons, banner) is hidden.
3. **Failed run keeps bolts.** Deliver one pod and let the timer run out (or set `RoundSeconds = 60`
   for this test only, then restore 360): "Out of time" and "+20 bolts".
4. **No pods.** A run with no delivery: "No bolts this run · Total <n>".
5. **Unlock toast.** The run that takes lifetime bolts past 40 shows the toast "Unlocked: Harbour
   Blue paint" with the debrief. Past 120: "Unlocked: Rust Red paint".
6. **Locker.** In the Dock, press **Locker**. It shows "Crane paint", one row per paint: "Equipped"
   on Crane Yellow, "Equip" on unlocked paints, "Locked · 120 lifetime bolts" (and 240) on the rest,
   and the footer "Next: Rust Red at 120 lifetime bolts (70 of 120)". **Equip** Harbour Blue: toast
   "Crane paint: Harbour Blue", and that row now reads "Equipped". **Close** works, and so does the
   **Locker** button. Open the Locker in the Debrief: the debrief hides until you close it.
7. **Locker during a run.** Start a run with the Locker open: it closes by itself, and the
   **Locker** button is hidden until the debrief.
8. **Paint on the crane.** With Harbour Blue equipped, claim the console: the bridge and trolley turn
   Harbour Blue in about a quarter second; the hook and the gantry frame stay yellow. **Exit**: the
   crane goes back to yellow.
9. **Polish, sound on and off.** On each delivery a short burst rises from the ferry pad (and the pad
   still flashes). The latch sounds heavier than before. The crane hums while the hook moves and is
   quiet while it waits (or the hum is left out and noted below). Jump into the water from the dock:
   a splash at the entry point; hopping in and out quickly gives at most one splash every 1.5 s. Mute
   the game and repeat: every moment still reads from the visuals. No screen shake anywhere.
10. **API access on.** Turn Studio API access on and press Play: no memory-mode warning, no banner.
    Earn bolts, Stop, Play again: the bolts and the equipped paint are still there.
11. **Shutdown save.** With API access on, finish a run and press **Stop** within about 2 s of the
    debrief. Play again: that run's bolts are there, and the Output had no save errors.
12. **Invite button.** Visible in the Dock and the Debrief, never during a run. After an **Out of
    time** debrief it appears only about 5 s after the debrief shows. Pressing it in Studio opens the
    invite prompt or shows the toast "Invites are not available here"; no red errors either way.

## 11. Milestone 3: two clients (Local Server, 2 players)

1. **Paint seen by the crew.** Client 1 has Rust Red unlocked (two full runs in memory mode reach
   140) and equips it. Client 1 claims the console: client 2 sees the rust red bridge and trolley with
   a yellow hook. Client 2 claims after client 1 exits: both see client 2's paint (or yellow).
2. **Own bolts only.** Each client's panel shows its own total, and each debrief line shows that
   player's own "+N bolts · Total T".
3. **Late joiner.** Client 2 joins during a run: no earnings line in that debrief, and its panel
   shows its own total.
4. **Equip in the debrief.** Both clients open the Locker and equip at the same time in the Debrief.
   Each sees their own choice; nothing errors.

## 12. Milestone 3: published private place (owner only; needs publishing approval)

These need real Roblox servers and DataStores. The owner publishes privately; Claude never publishes.

1. **Rejoin keeps bolts.** Earn bolts, leave, rejoin: the same total and paint.
2. **Two servers.** Temporarily set the place's max players to 1. Play on server A, then join from a
   second device with the same account while A is still open, so the account moves to a new server
   B. B shows "Loading bolts", then either the right total or "Progress is not saving right now",
   which clears within about 2.5 minutes. Bolts are never doubled and never lost. While it is not
   saving, the Locker shows "Progress did not load" (not "Locked") on paints this session has not
   unlocked, and a run gives no "Unlocked" toast for a paint the account already owned. Restore max
   players.
3. **Server shutdown.** Finish a run, then shut down all servers from the Creator Dashboard. Rejoin:
   that run's bolts are there.
4. **Invite on PC.** **Invite friends** opens the Roblox invite prompt. A friend who accepts can
   join (a reserved slot is not guaranteed). No reward appears anywhere.
5. **Invite on a phone.** Same on a real phone. The button does not overlap the thumbstick or the
   jump button.
6. **Funnel.** A day or two after a session with a fresh account, the Creator Dashboard funnel shows
   the steps `Joined`, `RunStarted`, `FirstHook`, `FirstDelivery`, `FirstDebrief`, each counted once.

## 13. Milestone 3 on touch and gamepad

1. **Reachable.** On an iPhone SE in emulation and on a tablet, **Locker**, **Invite friends**,
   **Equip**, and **Close** can be tapped (44 px or taller). With a gamepad, UI navigation reaches all
   of them.
2. **Layout.** On an iPhone SE, the bolts panel, buttons and save banner do not overlap the
   objective pill, the debrief, the thumbstick or the jump button. The debrief earnings line fits
   without cutting off.

## Results

Studio version: 0.749.0.7491426 Commit tested: 299ed06, then the two 3.12 fixes on top (3.9, 3.10, 3.12, 5 and a full run retested on the final code) Tester: Claude (Claude Code), driving Studio through the Roblox Studio MCP Date: 2026-12-06

This pass was run by Claude, not by the owner. Claude could start only solo **Test → Play**: the MCP
cannot open **Clients and Servers**, the Device emulator or the Script Analysis window. "Seen" means
Claude watched it happen in Studio (HUD text, instance positions recorded every frame on the client,
Output, screenshots). It does not replace the owner's pass. Rows marked **Not run** still need a
person in Studio or on a device.

| Check | Result | Notes |
|---|---|---|
| 1.1 Boot, no Output errors | Seen | No red errors. `Workspace.TideliftRuntime` exists, one `TideliftNet`. The first session printed 3 lines "ContentId rbxassetid://81504106 ... not found"; that ID is not in TIDELIFT code (likely the avatar) and did not appear in later sessions. After a fresh Studio launch the Output also showed red errors from Roblox's own `CorePackages` (a VoiceChatCore "Script timeout" that cascaded into ExpChat loading) and the default `PlayerScripts.ChatScript`; none came from TIDELIFT scripts. |
| 1.2 Spawn sees the goal | Partial | Objective **Start rescue**. First capture (ClockTime 17.8) was very dark. Retaken after f0d4f5e (ClockTime 14.5): bright and readable, with the gantry, hook and pod marker visible from spawn; the ferry still could not be picked out. Needs a human look. |
| 1.3 Start | Seen | HUD **Start** button: timer from 6:00 counting down, **Hook the pod**. The board prompt was not tried. |
| 1.4 Claim console | Partial | Buttons appear, target labelled "Training pad". In-world pad highlight not checked. Found the E-key conflict fixed in 3.12. |
| 1.5 Hook | Seen | Client local view recorded per frame: travel 1.2 s, lower, 0.23 s pause on the latch (Latch cue arrived), lift to carry height. Objective **Drop on the ferry**, target "Ferry pad". Sound and light pulse not judged. |
| 1.6 Carry | Seen | Pod horizontal offset to hook 0.00; cable length follows the hook (3.3 → 18.3 → 5.1). The only jumps came after two 200 ms Studio frame stalls and caught up in one frame (the pose is time-based). |
| 1.7 Drop | Seen | Pod rests on the ferry pad at (64, 12, 0); hook retracts; pod stays visible. |
| 1.8 Win and debrief | Seen | **Rescue complete**, "Pods delivered 1/1 · Time", credits lines, **Run again**, "Back to dock in Ns". Debrief appeared about 1.5 s after the hook arrived. |
| 1.9 Exactly one delivery | Seen | 1/1 every run; pod only on the ferry. |
| 1.10 Run again | Seen | Fresh run: 5:57 shortly after, **Hook the pod**, crane free, pod on the training pad. |
| 1.11 Debrief returns to Dock | Seen | Returned to Dock with **Start rescue** and a free crane. |
| 2.1 Matching state | Not run | Needs two clients. |
| 2.2 One owner | Not run | Needs two clients. |
| 2.3 Matching crane and pod | Not run | Needs two clients. |
| 2.4 Partner ping | Not run | Needs two clients. |
| 2.5 Exit handoff (idle) | Partial | Solo only: idle **Exit** (Backspace) kept the pod on the hook and freed the console; re-claiming and dropping worked. No second client. |
| 2.6 Exit during motion | Seen (solo) | Exit 0.1 s into a hook: pod stayed on the training pad, hook recovered upward, console free. |
| 2.7 Disconnect handoff | Not run | Needs two clients. |
| 2.8 Remaining player finishes | Not run | Needs two clients. |
| 2.9 Leaving range releases | Seen (solo) | Walked to 19 studs: "Too far from the console", crane buttons gone, walking normal. |
| 3.1 Double activation | Seen | F twice 120 ms apart, and **Hook/Drop** clicked twice 90 ms apart plus once mid-motion: one motion each time, pod hooked and not dropped. Blocked presses fire a local Denied cue by design; the toast and sound were not judged. |
| 3.2 Console race | Not run | Needs two clients. |
| 3.3 Timeout during travel | Seen | `RoundSeconds = 30` set in Studio's copy of `GameConfig` only (repo file never changed), restored to 360 and checksum-matched to the file afterwards. Drop sent at 0:03: hook stopped at (58.3, 25.6, 4.3) short of the ferry, pod back on the training pad, **Out of time**, "Pods delivered 0/1". The 60-seconds-left toast was not checked (a 30 s run is shorter than `TimeWarningSeconds`). |
| 3.4 Disconnect during latch | Not run | Needs two clients. |
| 3.5 Disconnect during drop | Not run | Needs two clients. |
| 3.6 Late join | Not run | Needs two clients. |
| 3.7 Replay keeps the HUD in sync | Not run | Needs two clients. |
| 3.8 Fall into water resets after 3 s | Seen | Moved the operator into the water at (-4, 8, 16): console released, new character on the safe dock 5.1 s later (3 s timer plus respawn load in Studio). Death by `Health = 0` also released the console and kept the idle pod on the hook. |
| 3.9 Reset crane prompt | Seen | Retested on R: idle Exit with the pod hooked, hold R 1.4 s: pod back on the training pad, hook home, prompt hidden again. Same with a simulated gamepad Y hold. Prompt disabled while operating, and hidden during Debrief even with the hook left over the ferry (an independent code review found it showing there; fixed and retested). |
| 3.10 Keys while operating | Seen | While operating next to both prompts: tap R, hold R 1.3 s, tap E: no prompt fired, still operator, pod still on the hook. Esc not tried. |
| 3.11 Two runs in a row | Seen | Five runs across sessions, each clean; Output held only the "Server ready" line. |
| 3.12 Console prompt is reachable | Seen (after two fixes) | **Failed first:** both prompts used E with `OnePerButton`, and from the east side the reset block is nearer, so a tap of E did nothing. Fix 1: `CraneService` enables **Reset crane** only when nobody operates and a reset would change something (fixed the at-rest case). Fix 2: **Reset crane** uses R / gamepad Y (`MapSpec` `keyboardKey` / `gamepadKey`). Retested from (-0.6, 15, 2.5), east of the console: at rest Reset is hidden and E claims; stalled (pod hooked, idle Exit) both prompts show together and E still claims with the pod kept on the hook. |
| 4 iPhone SE emulation | Not run | Device emulator needs the Studio UI. |
| 4 Tablet emulation | Not run | Device emulator needs the Studio UI. |
| 4 Real phone | Not run | Needs a phone. |
| 5 Gamepad | Partial | Simulated gamepad key codes through the MCP (they arrive as `UserInputType.Keyboard`): X at the console claims, X hooks, R1 accepted, B exits and walking returns, holding Y at the reset block resets the crane. A real controller, gamepad button hints and UI navigation to **Start** / **Run Again** were not tested. |

Script Analysis warnings: not collected (the MCP cannot read the Script Analysis window).
`selene src` reported 0 errors and 0 warnings.

### Milestone 2 results

Nothing in sections 6–9 has run yet. The server and client code for Milestone 2 had not been written
when these rows were added (2026-12-07, shared contracts only). Fill in a row only from a real
Studio or device run.

| Check | Result | Notes |
|---|---|---|
| 6.1–6.24 One client | Not run | Needs the Milestone 2 server and client steps, then Studio |
| 7.1–7.10 Two clients | Not run | Needs Clients and Servers in Studio |
| 8.1–8.8 Edge cases | Not run | Needs Studio |
| 9.1–9.2 Touch and gamepad | Not run | Needs the Device emulator, a controller and a real phone |

Map geometry was checked without Studio by a throwaway script (`m2geom.py` in the session scratchpad):
185 pass and 0 fail. That covers ramps, connections, flood exits, recoverable pods per stage, the crane
footprint, clearance and the gate. It does not replace sections 6–9.

### Milestone 3 results

Nothing in sections 10–13 has run. These rows were added with the Milestone 3 shared contracts
(2026-12-07). The Milestone 3 server and client code now exists and passes the static checks and the
mocked server simulation (`tests/sim`); none of it has run in Studio.

| Check | Result | Notes |
|---|---|---|
| 10.1–10.9 One client, Studio API access off | Not run | Needs Studio (Test → Play) |
| 10.10–10.12 One client, Studio API access on | Not run | Needs a published private place with Studio API access on |
| 11.1–11.4 Two clients | Not run | Needs Clients and Servers in Studio |
| 12.1–12.6 Published private place | Not run | Needs the owner to publish privately; real servers, phone and PC |
| 13.1–13.2 Touch and gamepad | Not run | Needs the Device emulator, a controller and a real phone |
| Motor hum sound choice | Not run | Record the built-in sound used, or "left out", after listening in Studio |

## Tuning log

Every number in `GameConfig.luau` is a starting hypothesis. Change it only after a playtest shows a
reason, and record the change here in the same commit.

| Date | Setting | Old | New | Why (what the playtest showed) | Tester |
|---|---|---|---|---|---|
| 2026-12-07 | `MapBuilder` LIGHT_CLOCK_TIME | 17.8 | 14.5 | First Studio pass (row 1.2): the spawn screenshot looked very dark and the ferry was hard to pick out. Owner to confirm by eye. | Claude (Studio MCP pass) |
| 2026-12-07 | `GameConfig.CraneFootprint` | X -20..72, Z 0..55 | X -74..72, Z -14..114 | Milestone 2 map design, not a playtest result: covers the warehouse, pier and three ferry pads inside the larger frame | Claude (contracts step) |
| 2026-12-07 | `MapSpec` HighCatwalk width (Z) | 8 | 12 | Milestone 2 map design, not a playtest result: the catwalk is part of the 12-wide high route | Claude (contracts step) |
| 2026-12-07 | `MapSpec` FerryLandingPad diameter | 12 | 8 | Milestone 2 map design, not a playtest result: three pads 9 studs apart | Claude (contracts step) |
