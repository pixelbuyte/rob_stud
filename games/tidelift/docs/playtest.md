# TIDELIFT Milestone 1 — playtest checklist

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

## Tuning log

Every number in `GameConfig.luau` is a starting hypothesis. Change it only after a playtest shows a
reason, and record the change here in the same commit.

| Date | Setting | Old | New | Why (what the playtest showed) | Tester |
|---|---|---|---|---|---|
| 2026-12-07 | `MapBuilder` LIGHT_CLOCK_TIME | 17.8 | 14.5 | First Studio pass (row 1.2): the spawn screenshot looked very dark and the ferry was hard to pick out. Owner to confirm by eye. | Claude (Studio MCP pass) |
