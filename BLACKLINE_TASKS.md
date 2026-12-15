# BLACKLINE task board | 13 Dec 2026

Use Downloads/BLACKLINE-WolfHunt.rbxl. This supersedes Wolves. This supersedes Four Winds, Dawn, Living, Motion, Summit, Realms, VaultPlus and Treasure. The older Skyfall-Cups and Career builds omit maps and skills. The active code checkout is ~/.codex/blackline-hq-integration-1213 on codex/hq-cosmetics. Studio-only assets are in the place. Do not overwrite it with a source-only Rojo build.

Check a box only after observing the result. Append the test and next action to TEAM_LOG.md. Keep releases, purchases and new products disabled.

## WolfHunt | 14 Dec
- [x] Studio live range test with Frost and Volt, both 100 to 79 to 34 HP on enemy bots.
- [x] WolfHunt packaged logic passed simulated 52-stud pursuit and momentary loss of visibility for both.
- [ ] Verify follow-through and sight memory in a fresh multiplayer session.

## Wolves | 14 Dec
- [x] Bake the owner-supplied blue FBX and futuristic GLB with 4 motion clips each. Verified the 72-frame Wolf-Duo.gif mesh preview.
- [x] Shop > Companions > Cairn > Style. Frost is 3/4, Volt is 4/4. Shared purchase and bond. Offline checks/wolves passed three levels, ownership and cooldowns on the packaged server code with simulated targets.
- [x] All style camera and actor path checks passed 20772 samples in checks/motion.
- [ ] Open Wolves locally and check visual fit, two-player skill replication and rejoining with saved style. Studio left closed.

## Four Winds | 14 Dec
- [x] Four animated backgrounds for the shop and unlock stages. Downloads/BLACKLINE-Partners/Four-Winds.gif shows all four loops.
- [x] Lune checked 192 companion frames and 64 lobby frames in the local place against the rendered sources, including reduced motion, hidden pause and cleanup.
- [ ] Verify Studio playback, mobile frame pacing and transitions when switching companions. Studio left closed.

## Dawn | 14 Dec
- [x] Illustrated opening movie with 27 character poses, 64 frames and a GIF in Downloads/BLACKLINE-Partners/BLACKLINE-Dawn.gif. Rebuild with illustrated.cjs and restore-career.luau.
- [x] checks/living.luau verified each packaged frame against the original RGBA hash before GIF palette conversion.
- [ ] Check frame pacing and opening UI on hardware. Studio remains closed.

## Living | 14 Dec
- [x] Opening scene with Aerie flight, Cairn, animated operator, palms, leaves, moving moon and volcano. Preview in Downloads/BLACKLINE-Partners/Living-Hangar.gif.
- [x] Offline check of the packaged player with a simulated image target verified 64 distinct frames, hidden pause, reduced motion and disposal.
- [ ] Check frame pacing and opening UI in Studio and on a phone. This loop is for the opening screen only.

## Motion | 14 Dec
- [x] Realms Studio preview showed the illustrated environments. Shop client confirmed RealmCairn. Sound assets loaded.
- [x] Decode both four-second animated previews in Downloads/BLACKLINE-Partners. Verified 64 frames each at 864 × 486.
- [x] Compile Motion and check cinematic math. Lune checks/motion passed 8078 samples over seven scenes and two aspect ratios.
- [ ] Play Motion to verify live bite and horn sync, Brineback slam, particle layers, reduced motion, phone framing and audio mix. Studio was saved and closed on request.
- [ ] Check two-player attack replication. No balance changes intended.

## Islands build
- [x] Reduce Studio to one local window. Verified one process, BLACKLINE-Islands.rbxl.
- [x] Recover original Ember Isle from MapReplacementBackups. Verified volcano and 16 spawns plus encounter setup and rotation.
- [x] Remove duplicate Ashwater from Workspace while retaining a backup. Verified two Ashwater activations with six bots each.
- [x] Restore Ember Isle and Breakwater to vote pool and rotation. Local Studio server test used MatchSystem.prepare and bot respawn. Six bots on each map, X bounds Frostline -100..111, Ashwater -6174..-5837, Ember Isle 5522..6477, Breakwater -134..115, Ashwater again -6161..-5837. Temporary audit script removed.
- [x] Match HQ companions to wild height. Studio measured actual MeshParts for Brineback 3.2, Aerie 3.4, Buoy 3.5, Cairn 4.2 studs. Increased spacing.
- [x] Restore all four banner thumbnails and main Armory preview code. Preview.show returned visible map art for District 09, Ember, Frost and Bloom. Check small screens separately.
- [x] Restore Breakwater server wildlife. All four spawned in a simulated active phase. Lune wildlife-smoke passed movement, progression and lives.
- [ ] Test live player bond and skills in a real Breakwater match. Use /cwmap Breakwater before queuing in Studio. Approach a wild companion and hold E. Aerie must land first, E rides or F scouts and slams. Cairn E switches aim mode after bonding, F triggers manual gaze. Buoy climbs, scans and deploys a rope. Brineback venom and stomp are automatic. See AllMaps below for equipped skills.
- [ ] Verify normal vote and full rounds on Ashwater and Ember Isle, player spawns, bot traversal, terrain and late joins. Check distant streaming and residual asset warning 81504106.
- [x] Owner requested skills everywhere. See the AllMaps test below.

## Earlier work and open requests
- [x] Local shop search, stats, alternate Cairn and Aerie looks, seven intro paths, 100,250 CR owner test balance, level previews and four career cups. See SKYFALL_HANDOFF.md and CAREER_HANDOFF.md in Downloads/BLACKLINE-Partners for test scope.
- [ ] Compare 63 original GLBs with 64 gallery entries. Correct mismatches and replace remaining placeholder art. Verify all on mobile.
- [ ] Finish Cairn jaw closure, teeth, nose and inset eyes on the original rig. Review Aerie rings, Buoy rope, Brineback textures and animations with Claude.
- [ ] Finish sound, partner encounters, ring effects and Ember volcano drop. Current intro uses doubles and does not interrupt or eliminate live players.
- [ ] Verify all six HQ stations by walking up and using R. Finish physical trophy shelves. Verify gestures, ownership, duplicate rejection, banner saves, real XP and cups with two clients and rejoin.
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

## AllMaps | latest local build
- [x] Local cart purchased all four (100250 to 74250 CR), equipped Aerie, then simulated active rounds via MatchSystem.prepare and changed equipped charm for each species. 36 nearby spawns on Floodline, Blacksite, Frostline, District09, CanalWard, Ashwater, EmberIsle, Monastery and Breakwater. Waiting cleared the field companion.
- [x] Y on Ember Isle launches equipped Aerie directly. Space climbed from 29.7 to 50.4. Z zoomed from 72 degrees to 41.29 and 21.34. Camera returned on map switch. Y exits, E at perch rides, F or click in flight dives. No passive scanning.
- [x] Counted 74 unique ArtSource values while Breakwater active, two skinned bikes, 20 HQ prompts, 10 workbench prompts and four recovery prompts. Monastery R healed from 50 to 75. Three prototype viewport cameras and clones verified. See tools/blackline/allmaps-placements.csv.
- [x] Called HQ handlers for cups, contracts, items, guide, daily, storefront and Cairn preview without exceptions. Check physical placement and interactions separately.
- [ ] Test real queued matches with two players owning the same species, all abilities on all maps, mobile and rejoining. Test Buoy rope geometry, Cairn manual prompt visibility and Brineback timing.
- [ ] Ride both bikes, review facade and garden collisions, finish functional equipment for Gadget_C, Gadget_D and goggles. Rider armor stand currently gives guidance. Workshop opens inventory pending crafting.
- [ ] Reconcile separate Gallery/Wolves experiments before merging. No publication. Local Studio CR and unlocks reset on stop.

## Treasure | 14 Dec 2026
Local build with the AllMaps features plus the following work. The Studio Edit checks are in tools/blackline/checks. These use temporary fixtures and do not replace actual multiplayer or device testing.
- [x] Two simulated owners per species. Distinct positions, another owner's launch rejected, second owner retained after first cleanup.
- [x] Flight touch control layout. Eight buttons fit without overlap at five tested resolutions. Check gestures on actual hardware.
- [x] Seven viewport films with chest jewelry, new effects and partner poses. Studio sampled 49 frames per scene and saw two character meshes at peak in all five partner scenes.
- [x] Shop alias and skill search. Studio matched wolf, eagle, turtle, robot and VIOLET wolf. A literal malformed query returned zero results.
- [x] Three local Breakwater tools displayed compass, return pin and 2x optics readings in Studio with simulated input state. Hold R at an exhibit. J uses it and K dismisses it. Touch controls are provided. Navigation and optical zoom only.
- [x] Four chest designs saved in treasure-chests.png. The films use modeled split chests inspired by the sheet. No PNG uploaded.
- [ ] Full Play review on Treasure. Check opening, checkout, search and empty states, film timing, gear hotkeys and lens reset, mobile input, queued two-client play and rewards. Local memory was too low for a safe multi-client launch. The earlier backlog remains open unless superseded here.

## Vault | 14 Dec 2026
- [x] Companion chest PNG embedded in unlock and preview scenes. Local Studio buy triggered Cairn Relay, Aerie preview rendered. Reduced-motion static version and cleanup passed. In-match purchases retain the existing toast.

## VaultPlus | 14 Dec 2026
- [x] Single-client local shop tests for all four companion reveals, duplicate rejection, mixed receipts and compact in-match cards. Simulated InMatch to HQ showed queued scenes. The replay queue is local to the session.
- [ ] Verify a full queued multiplayer round and spectator view on mobile.
