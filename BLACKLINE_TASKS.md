# BLACKLINE task board | 13 Dec 2026

Use Downloads/BLACKLINE-Islands.rbxl. The older Skyfall-Cups and Career builds omit maps and skills. The active code checkout is ~/.codex/blackline-hq-integration-1213 on codex/hq-cosmetics. Studio-only assets are in the place. Do not overwrite it with a source-only Rojo build.

Check a box only after observing the result. Append the test and next action to TEAM_LOG.md. Keep releases, purchases and new products disabled.

## Islands build
- [x] Reduce Studio to one local window. Verified one process, BLACKLINE-Islands.rbxl.
- [x] Recover original Ember Isle from MapReplacementBackups. Verified volcano and 16 spawns plus encounter setup and rotation.
- [x] Remove duplicate Ashwater from Workspace while retaining a backup. Verified two Ashwater activations with six bots each.
- [x] Restore Ember Isle and Breakwater to vote pool and rotation. Local Studio server test used MatchSystem.prepare and bot respawn. Six bots on each map, X bounds Frostline -100..111, Ashwater -6174..-5837, Ember Isle 5522..6477, Breakwater -134..115, Ashwater again -6161..-5837. Temporary audit script removed.
- [x] Match HQ companions to wild height. Studio measured actual MeshParts for Brineback 3.2, Aerie 3.4, Buoy 3.5, Cairn 4.2 studs. Increased spacing.
- [x] Restore all four banner thumbnails and main Armory preview code. Preview.show returned visible map art for District 09, Ember, Frost and Bloom. Check small screens separately.
- [x] Restore Breakwater server wildlife. All four spawned in a simulated active phase. Lune wildlife-smoke passed movement, progression and lives.
- [ ] Test live player bond and skills in a real Breakwater match. Use /cwmap Breakwater before queuing in Studio. Approach a wild companion and hold E. Aerie must land first, E rides or F scouts and slams. Cairn E switches aim mode after bonding, F triggers manual gaze. Buoy climbs, scans and deploys a rope. Brineback venom and stomp are automatic. Equipped followers on other maps are cosmetic.
- [ ] Verify normal vote and full rounds on Ashwater and Ember Isle, player spawns, bot traversal, terrain and late joins. Check distant streaming and residual asset warning 81504106.
- [ ] Confirm whether equipped companions should gain abilities beyond Breakwater. Additional maps need valid paths, perches and rope anchors.

## Earlier work and open requests
- [x] Local shop search, stats, alternate Cairn and Aerie looks, seven intro paths, 100,250 CR owner test balance, level previews and four career cups. See SKYFALL_HANDOFF.md and CAREER_HANDOFF.md in Downloads/BLACKLINE-Partners for test scope.
- [ ] Compare 63 original GLBs with 64 gallery entries. Correct mismatches and replace remaining placeholder art. Verify all on mobile.
- [ ] Finish Cairn jaw closure, teeth, nose and inset eyes on the original rig. Review Aerie rings, Buoy rope, Brineback textures and animations with Claude.
- [ ] Finish sound, partner encounters, ring effects and Ember volcano drop. Current intro uses doubles and does not interrupt or eliminate live players.
- [ ] Connect six HQ stations and physical trophy shelves. Verify gestures, ownership, duplicate rejection, banner saves, real XP and cups with two clients and rejoin.
- [ ] Complete saved loadouts, battle pass, results, skill art, rarity badges and mobile controls. Confirm every level through 30.
- [ ] Integrate full FFA, duel and tournament queues. Standalone rule checks cover only part of the work.
- [ ] Finish Breakwater vehicles, tunnels and destructible scenery. Verify Monastery, District 09, Frostline and Blacksite. Test goggles and slash systems in the combined place.
- [ ] Audit requested third-party dependencies for license and compatibility before installing. Resolve GitHub authentication and push the branch.
- [ ] Later per owner request, revisit parties, ranked, crafting, outfits, premium UI, tutorial and missions. No companion Robux checkout without approved products.

Rebuild from repo root with Lune 0.11.2 using a fresh destination path.

    lune run tools/blackline/restore-career.luau path/to/BLACKLINE-Career.rbxl path/to/new.rbxl

## Flight build | BLACKLINE-Flight.rbxl supersedes Islands
- [x] Optional Aerie chase camera and steering on Breakwater. F at perch for scout, Y to toggle, W/S forward or backward, A/D turn, Space/Left Ctrl climb or descend. E still rides. Studio simulated bond and verified Y both ways, climb, turn, forward motion and timeout. See BLACKLINE-Partners/AerieFlight.jpg.
- [ ] Verify normal prompt through a queued match, mobile touch controls, remote spectator view and multiplayer latency. Flight currently returns to patrol after input timeout.

## Talon build | BLACKLINE-Talon.rbxl supersedes Flight
- [x] Breakwater Aerie first-person view, no automatic scan or grab. F at perch, Y to pilot, Z to zoom 1/2/4x, mouse to aim and F or left click to dive. Studio verified 4x, camera return and one 36 HP hit on a temporary opponent under simulated match conditions.
- [x] Verified 74 named instances on server startup. See tools/blackline/talon-placements.csv for 64 import entries and 10 existing library assets, including five already in HQ. New placements are visual only.
- [ ] Review model orientation, visual clipping, mobile flight controls and multiplayer diving. Test real match entry, asset loading and HQ interactions.
