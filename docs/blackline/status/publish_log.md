# Publish log

Overnight run, 2026-12-09. The owner asked for a publish after each tested addition, or about every 24 minutes.

| Time (UTC) | What | Saved | Published |
|---|---|---|---|
| ~18:45 | Code synced (Monastery map, Bellvine + Roof Gnawer encounters, skills wave 1: powers/anim player/cloak/gadgets/revive shop). Smoke test clean: server ready, 8 arenas, no errors. All 7 encounter tests passed (below). | Yes: place version 177 (save_place) | **No.** Publishing needs the owner to approve Studio control in the Claude app on the laptop, and the owner is over Remote Control. |

## Encounter tests (Studio Play, one human + bots, dev commands)

1. **Bellvine solo, full 20 s.** Held 20.2 s, anchored, 0 damage, released on timeout.
2. **Teammate cuts early.** A dummy teammate walked to a knot and held Cut Roots; released at ~13 s. An immediate re-grab was refused (3 s immunity).
3. **Invited friend too late.** The friend arrived at 23 s; the trap had already ended, so it resolved normally.
4. **Simultaneous dragon claim.** Bot and player claimed in the same frame: the first was accepted, the second refused.
5. **Friendly immunity.** Flame Burst: the rider and every teammate (bots and dummy) were immune.
6. **Opponent damage.** The enemy dummy was hit, 100 -> 45.
7. **Clean landing at expiry.** Autopilot landed on the pad; the player stood on the pad, not seated or anchored, WalkSpeed 16, DragonRider cleared.
- **Round end during a trap:** `/cwend` released the held player, removed every root cage, and the dragon was gone.
- **Client HUD:** "Trapped • 17s" banner and a large CALL FOR HELP button are shown (screenshot taken).

## Not done

- **Tripo models** (rifle, scope, Bellvine, Roof Gnawer, Cloister Husk, in `assets/tripo/monastery/`) are not in the game. Studio refuses uploads from folders the owner hasn't approved (Assistant Settings -> MCP Permissions).
- **Landscape-phone clips** not recorded yet.
